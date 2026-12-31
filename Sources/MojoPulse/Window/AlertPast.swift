import Foundation

/// "What this Mac's history says" under an alert: the last 30 days as a strip of
/// days, and up to three facts. Nothing here is guessed: what the history does
/// not hold is left out.
struct AlertPast: Equatable {
    struct Bar: Equatable, Identifiable {
        /// 0 is the oldest day of the strip, 29 is today.
        let day: Int
        /// 0 to 1, against the longest.
        let height: Double
        var label: String?
        /// The day's number alone, for a narrow strip.
        var short: String?
        var id: Int { day }
    }
    /// nil when there is no strip to draw.
    var bars: [Bar]?
    var facts: [AlertFact]

    static let days = 30

    @MainActor
    static func make(_ g: AlertGroup, _ memory: AlertMemory, scene: AlertScene = AlertScene(), now: Date = Date(), calendar: Calendar = .current) -> AlertPast? {
        guard !memory.failed, g.id != AlertGroup.startup else { return nil }
        let i = g.lead, c = g.context, key = AlertSubject.key(template: i.templateKey, signature: i.signature, context: c)
        let from = calendar.startOfDay(for: calendar.date(byAdding: .day, value: -(days - 1), to: now) ?? now)
        func fact(_ name: String, _ value: String?) -> AlertFact? { value.map { AlertFact(name: name, value: $0) } }
        func times(_ n: Int) -> String { n == 1 ? "Only this once" : "\(n) times" }

        /// "You quit Docker, and it ended in 2 min", from the last time before this one.
        func last(_ runs: [AlertMemory.Run]) -> AlertFact? {
            guard let r = runs.last(where: { !$0.ids.contains(i.id) && $0.end != nil }), let end = r.end else { return nil }
            let name = "Last time, " + AlertWords.day(r.start, now: now, calendar: calendar)
            if let did = r.last.context["did"], did.hasPrefix("quit "), let at = r.last.context["did_at"].flatMap(TimeInterval.init) {
                let after = end.timeIntervalSince1970 - at, app = String(did.dropFirst(5))
                return fact(name, after >= 0 && after < 30 * 60 ? "You quit \(app), and it ended in \(after < 60 ? "less than a minute" : AlertWords.length(after))" : "You quit \(app), but it went on")
            }
            if memory.answers(r.last.signature).contains(where: { abs($0.at.timeIntervalSince(end)) < 5 }) { return fact(name, "You dismissed it") }
            return r.busy >= 60 ? fact(name, "It ended after \(AlertWords.length(r.busy))") : nil
        }
        /// The one that is open now is not over yet.
        func length(_ r: AlertMemory.Run) -> TimeInterval { r.ids.contains(i.id) ? max(r.busy, now.timeIntervalSince(i.startedAt)) : r.busy }
        /// One bar a day, as high as that day's time compared with the longest day.
        func strip(_ runs: [AlertMemory.Run], open: Bool) -> [Bar]? {
            var total: [Int: TimeInterval] = [:]
            for r in runs where r.start >= from { total[calendar.dateComponents([.day], from: from, to: calendar.startOfDay(for: r.start)).day ?? 0, default: 0] += max(60, length(r)) }
            if open { total[days - 1] = max(total[days - 1] ?? 0, 60) }
            guard let most = total.values.max(), total.count > 1 else { return nil }
            return total.sorted { $0.key < $1.key }.map { Bar(day: $0.key, height: max(0.15, $0.value / most), label: open && $0.key == days - 1 ? "Now" : nil) }
        }

        switch i.templateKey {
        case "event.panic":
            func when(_ e: AlertMemory.Event) -> Date { e.context["evidence_ts"].flatMap(TimeInterval.init).map(Date.init(timeIntervalSince1970:)) ?? e.start }
            var all: [AlertMemory.Event] = []
            for e in memory.events("restart").sorted(by: { when($0) < when($1) }) where all.last.map({ when(e).timeIntervalSince(when($0)) > 30 * 60 }) ?? true { all.append(e) }
            let n = c["times"].flatMap(Int.init) ?? 1, mine = Array(all.suffix(n)), before = all.dropLast(n)
            guard let first = mine.first else { return nil }
            let bars = mine.filter { when($0) >= from }.map { e in
                Bar(day: calendar.dateComponents([.day], from: from, to: calendar.startOfDay(for: when(e))).day ?? 0, height: 0.8, label: AlertWords.day(when(e), now: now, calendar: calendar), short: "\(calendar.component(.day, from: when(e)))")
            }.reduce(into: [Bar]()) { if $0.last?.day != $1.day { $0.append($1) } }
            var facts: [AlertFact?] = []
            let watched = memory.since.map { when(first).timeIntervalSince($0) } ?? 0
            if watched >= 21 * 86400 { facts.append(fact("Before this", before.isEmpty ? "Never in \(AlertWords.months(watched))" : "\(before.count) restart\(before.count == 1 ? "" : "s") in \(AlertWords.months(watched))")) }
            let causes = mine.map { $0.context["cause"].flatMap(PanicReport.Cause.init) }, ups = mine.compactMap { $0.context["uptime"].flatMap(TimeInterval.init) }
            if let cause = causes.last ?? nil {
                if n == 1 { facts.append(fact("Cause", AlertWords.upperFirst(cause.words))) } else if !causes.contains(nil) { facts.append(fact("Same cause each time", Set(causes).count == 1 ? "Yes, \(cause.words)" : "No, last \(cause.words)")) } else { facts.append(fact("Cause of the last one", AlertWords.upperFirst(cause.words))) }
            }
            if let low = ups.min(), let high = ups.max() {
                let a = Int(low / 86400), b = Int(high / 86400)
                facts.append(n == 1 ? fact("On before it", AlertWords.span(low)) : ups.count == n ? fact("On before each one", b == 0 ? "Less than a day" : a == b ? AlertWords.span(high) : "\(max(1, a)) to \(b) days") : nil)
            }
            let known = facts.compactMap { $0 }
            return bars.count < 2 && known.isEmpty ? nil : AlertPast(bars: bars.count > 1 ? bars : nil, facts: known)

        case "memory.warn", "memory.critical", "swap.heavy", "swap.severe", "cpu.sustained.watch", "cpu.sustained.issue", "thermal.serious", "thermal.critical":
            // The same kind of load, and only when it went on long enough to matter.
            let kinds = i.category == .memory || i.category == .swap ? ["memory.", "swap."] : i.category == .cpu ? ["cpu."] : ["thermal."]
            let runs = memory.runs(key, where: { e in kinds.contains { e.template.hasPrefix($0) } }).filter { $0.start >= from && ($0.ids.contains(i.id) || $0.busy >= AlertJudge.load) }
            guard !runs.isEmpty else { return nil }
            let longer = runs.count > 2 && zip(runs, runs.dropFirst()).allSatisfy { length($0) < length($1) }
            let apps = runs.compactMap { AlertWords.busiest($0.last.context) }, top = Dictionary(grouping: apps) { $0 }.max { $0.value.count < $1.value.count }
            return AlertPast(bars: strip(runs, open: true), facts: [
                fact("In the last 30 days", times(runs.count) + (longer ? ", longer each time" : "")),
                runs.count > 1 ? top.flatMap { $0.value.count == runs.count ? fact("Biggest app each time", $0.key) : $0.value.count * 2 > runs.count ? fact("Biggest app most times", $0.key) : nil } : nil,
                last(runs)
            ].compactMap { $0 })

        case "cpu.runaway":
            let runs = memory.runs(key).filter { $0.start >= from }
            guard !runs.isEmpty else { return nil }
            return AlertPast(bars: strip(runs, open: true), facts: [fact("In the last 30 days", times(runs.count)), c["usual"].flatMap(TimeInterval.init).flatMap { fact("It usually stops within", AlertWords.span($0, up: true)) }, last(runs)].compactMap { $0 })

        case let k where k == "network.offline" || k == "network.degraded" || k.hasPrefix("network.degrade."):
            let gone = i.templateKey == "network.offline", net = c["net"]
            let runs = memory.runs(key, where: { gone ? $0.template == "network.offline" : $0.template != "network.offline" && $0.context["net"] == net }).filter { $0.start >= from }
            guard !runs.isEmpty else { return nil }
            let done = runs.filter { !$0.ids.contains(i.id) && $0.end != nil }.map(\.busy).sorted()
            return AlertPast(bars: strip(runs, open: true), facts: [fact("In the last 30 days", times(runs.count)), done.count >= 3 ? fact("Usually back within", AlertWords.span(done[done.count * 3 / 4], up: true)) : nil, last(runs)].compactMap { $0 })

        case "event.crash":
            let runs = memory.runs(key).filter { $0.start >= from }
            guard !runs.isEmpty else { return nil }
            return AlertPast(bars: strip(runs, open: false), facts: [fact("In the last 30 days", runs.count == 1 && (c["count"].flatMap(Int.init) ?? 1) < 2 ? "Only this once" : "On \(runs.count) day\(runs.count == 1 ? "" : "s")"), fact("The time before", runs.dropLast().last.map { AlertWords.day($0.start, now: now, calendar: calendar) })].compactMap { $0 })

        case "security.unexpectedListener", "security.devServerExposed":
            let first = memory.events(key).map(\.start).min() ?? i.startedAt
            let others = memory.keys(startingWith: "port|").filter { $0 != key }
            let allowed = others.filter { k in Set(memory.events(k).map(\.signature)).contains { s in memory.answers(s).contains { $0.feedback == .mutedForever } } }.count
            return AlertPast(bars: nil, facts: [
                fact("First seen", calendar.isDate(first, inSameDayAs: now) ? "Today" : AlertWords.day(first, now: now, calendar: calendar)),
                others.count > 1 && allowed > 0 ? fact(c["project"] == nil ? "Similar programs" : "Similar projects", "You allowed \(allowed) of \(others.count)") : nil,
                scene.isOpenWiFi || c["away"] != nil ? fact("This network", "Not secure") : scene.network.flatMap { fact("This network", "\($0), private") }
            ].compactMap { $0 })

        case "security.suspectProcess", "security.unsignedApp", "security.connFlagged", "ai.newPlace", "security.insecureWifi", "network.lan.gatewayMAC", "around.stranger", "around.copy", "around.input", "around.popups", "around.flag", "apps.maker", "apps.hidden", "apps.person", "addons.bad", "addons.keys", "addons.maybe", "addons.address", "addons.program", "addons.skill", "addons.start":
            let runs = memory.runs(key).filter { !$0.ids.contains(i.id) }
            guard memory.since != nil else { return nil }
            return AlertPast(bars: nil, facts: [fact("Seen before", runs.last.map { "\(runs.count == 1 ? "Once" : "\(runs.count) times"), last on \(AlertWords.day($0.start, now: now, calendar: calendar))" } ?? "Never on this Mac")].compactMap { $0 })

        case "battery.charger", "battery.chargerCritical":
            let runs = memory.runs(key, where: { $0.template.hasPrefix("battery.charger") }).filter { $0.start >= from }
            return runs.count > 1 ? AlertPast(bars: strip(runs, open: true), facts: [fact("In the last 30 days", times(runs.count)), last(runs)].compactMap { $0 }) : nil

        default: return nil
        }
    }
}

extension PanicReport.Cause {
    var words: String {
        switch self {
        case .graphics: "a graphics crash"; case .sleep: "a problem with sleep"; case .memory: "memory ran out"
        case .accessory: "an accessory or its driver"; case .stuck: "a part of macOS got stuck"; case .macos: "a fault in macOS or a driver"
        }
    }
}

extension AlertWords {
    /// "7 months", "5 weeks".
    static func months(_ t: TimeInterval) -> String {
        let d = Int(t / 86400)
        return d < 61 ? "\(max(1, d / 7)) weeks" : "\(Int((t / 86400 / 30.44).rounded())) months"
    }
}

// MARK: - Kept quiet

/// One line of what Pulse saw and did not interrupt for.
struct AlertQuietRow: Equatable, Identifiable {
    let id: String, icon: String, title: String, text: String
    var asked = false
    /// Quiet because other Macs know it.
    var others = false

    @MainActor
    static func make(_ k: AlertMemory.Kept, _ memory: AlertMemory, now: Date = Date(), calendar: Calendar = .current) -> AlertQuietRow {
        let c = k.last.context, n = k.events.count, why = k.last.quiet ?? .noted
        func v(_ key: String) -> String? { AlertWords.value(c, key) }
        let times = n == 1 ? "" : n == 2 ? ", twice" : ", \(n) times"
        /// "Each time for less than 4 minutes"
        let longest = AlertWords.span(k.events.map { $0.busy ?? ($0.end ?? now).timeIntervalSince($0.start) }.max() ?? 0, up: true)
        let brief = "\(n == 1 ? "It ended in" : "Each time for") less than \(longest)"
        func earlier() -> String? { memory.events(k.key).first { $0.quiet == nil }.map { "Pulse told you about it on \(AlertWords.day($0.start, now: now, calendar: calendar))" } }
        func row(_ icon: String, _ title: String, _ text: String) -> AlertQuietRow { AlertQuietRow(id: k.key, icon: icon, title: title, text: why == .dismissed ? "You dismissed it less than a day before" : text, asked: memory.alwaysTell.contains(k.key), others: why == .others) }
        // New here, and only a busy processor can get here.
        if why == .others, let name = v("name") ?? v("topCPU") {
            return row("cpu", (MacPart.named(name)?.did ?? "\(name) used a lot of processor") + times, "New here, but \(v("others") ?? "20") or more other Macs see it too")
        }

        switch k.last.template {
        case "cpu.runaway":
            let name = v("name") ?? "A program", days = Set(memory.events(k.key).filter { now.timeIntervalSince($0.start) < 30 * 86400 }.map { calendar.startOfDay(for: $0.start) }).count
            return row("cpu", "\(name) used a lot of processor\(times)", why == .usual ? "It does this \(days >= 15 ? "most days" : "often"), and it \(n == 1 ? "" : "always ")ended within \(longest)" : brief)
        case "event.crash": return row("app", "\(v("app") ?? "A helper") quit\(times)", "It is a helper in the background, not an app you had open")
        case "security.suspectProcess", "security.unsignedApp":
            let by = v("by"), name = v("name") ?? "A program"
            let text = switch by { case "macOS": "It is part of macOS"; case "Simulator": "It ran inside the iPhone Simulator, not on this Mac"; case "folder": "It sits in the folder of a developer tool"; case let by?: "\(by) started it"; case nil: earlier() ?? "Pulse has seen it before" }
            return row("checkmark.square", "\(name) looked unusual\(times)", text)
        case "security.unexpectedListener", "security.devServerExposed": return row("powerplug", "\(v("project") ?? v("process") ?? "A program") opened to your network again\(n > 1 ? times : "")", earlier() ?? "Pulse has seen it before")
        case "security.persistenceNew":
            let allowed = memory.answers(k.last.signature).last { $0.feedback == .mutedForever }.map { "You allowed it on \(AlertWords.day($0.at, now: now, calendar: calendar))" }
            return row("power", "\(AlertWords.upperFirst(AlertWords.startupName(v("name")))) added itself to startup again", allowed ?? earlier() ?? "It is the same item as before")
        case "network.connNewCountry": return row("map", "\(v("name") ?? "An app") connected to a new country", v("place").map { "\($0). Apps often move to a server elsewhere" } ?? "Apps often move to a server elsewhere")
        case "network.guestsApart": return row("person", "\(AlertWords.upperFirst(v("ssid") ?? "this Wi-Fi")) hides guests from each other", "It can look like a fake router. Pulse checked: the real router is answering")
        case let t where t == "network.offline" || t == "network.degraded" || t.hasPrefix("network.degrade."):
            let gone = k.events.contains { $0.template == "network.offline" }
            return row("wifi", "The internet \(gone ? "dropped" : "was slow")\(times)", why == .usual ? "That is normal for \(v("net") ?? "this network")" : brief)
        case let t where t.hasPrefix("memory.") || t.hasPrefix("swap."): return row("memorychip", "Memory ran low\(times)", brief)
        case let t where t.hasPrefix("cpu."): return row("cpu", "The processor was busy\(times)", brief)
        case let t where t.hasPrefix("thermal."): return row("thermometer.medium", "This Mac ran hot\(times)", brief)
        default:
            let g = AlertGroup(id: "", incidents: [Incident(category: .system, severity: .info, detectorID: k.last.template, templateKey: k.last.template, context: c, signature: k.last.signature, startedAt: k.last.start)])
            let text = AlertText.make(g, now: now, calendar: calendar)
            return row(g.icon, text.title + times, text.sub)
        }
    }

    /// "14 things kept quiet this week"
    static func title(_ n: Int) -> String { "\(n) thing\(n == 1 ? "" : "s") kept quiet this week" }
    static func short(_ n: Int) -> String { "\(n) kept quiet this week" }
}
