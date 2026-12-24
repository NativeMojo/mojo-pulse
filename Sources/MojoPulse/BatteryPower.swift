import Foundation
import IOKit

// A Mac can be plugged in and still run its battery down, when it uses more
// than the charger gives. macOS goes on saying "charging" or "AC power", so
// this works it out from the battery level and the measured power.

/// Where this Mac's power comes from, in watts.
struct PowerFlow: Sendable, Equatable {
    /// From the charger. nil on battery; 0 for the first moments after plugging
    /// in, until macOS has measured it.
    var incoming: Double?
    var used: Double
    var isMeasuring: Bool { incoming.map { $0 < 1 } ?? false }
}

enum PowerReader {
    /// Cheap: a few values from the battery driver, no process and no rights
    /// needed. nil when this Mac does not report them.
    static func read(isPluggedIn: Bool) -> PowerFlow? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        func value(_ key: String) -> Any? { IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
        func whole(_ v: Any?) -> Int64? { (v as? NSNumber)?.int64Value }
        let telemetry = value("PowerTelemetryData") as? [String: Any]
        return flow(isPluggedIn: isPluggedIn, milliwattsIn: whole(telemetry?["SystemPowerIn"]), milliwattsUsed: whole(telemetry?["SystemLoad"]),
                    milliamps: whole(value("InstantAmperage")), millivolts: whole(value("Voltage")))
    }

    static func flow(isPluggedIn: Bool, milliwattsIn: Int64?, milliwattsUsed: Int64?, milliamps: Int64?, millivolts: Int64?) -> PowerFlow? {
        func watts(_ mw: Int64?) -> Double? { mw.flatMap { (0...500_000).contains($0) ? Double($0) / 1000 : nil } }
        if isPluggedIn {
            guard let given = watts(milliwattsIn), let used = watts(milliwattsUsed) else { return nil }
            // Right after plugging in, both still describe the time before.
            guard given >= 1, used >= 1 else { return PowerFlow(incoming: 0, used: used) }
            return PowerFlow(incoming: given, used: used)
        }
        // The current is measured now; the telemetry can be a minute old.
        if let milliamps, let millivolts, milliamps < 0, millivolts > 0, let w = watts(-milliamps * millivolts / 1000), w > 0 { return PowerFlow(incoming: nil, used: w) }
        return watts(milliwattsUsed).flatMap { $0 >= 1 ? PowerFlow(incoming: nil, used: $0) : nil }
    }
}

/// The battery going down although the charger is plugged in.
struct ChargeFall: Sendable, Equatable {
    /// When the level left `from`, and the lowest it has been since.
    var since: Date, from: Int, low: Int
    /// At the pace of the last while. nil while that can't be told.
    var minutesLeft: Int?
    /// Averages over the last minutes. nil when this Mac does not report them.
    var incoming: Double?, used: Double?
    /// When it came down to 10%.
    var almostEmptyAt: Date?
    var isAlmostEmpty: Bool { almostEmptyAt != nil }
}

/// Follows the level while plugged in and says when it is really falling. A
/// full battery drifting a few points, or one busy minute, is not that.
struct FallWatch: Codable, Equatable {
    struct Mark: Codable, Equatable { var at: Date, percent: Int }

    static let almostEmpty = 10
    /// Above this a falling level costs nobody anything yet.
    static let quietAbove = 80
    private static let pace: TimeInterval = 10 * 60, memory: TimeInterval = 30 * 60, settled: TimeInterval = 10 * 60

    /// Where the fall began, then one for every new lowest level.
    private(set) var marks: [Mark] = []
    private(set) var isFalling = false
    private(set) var seen: Date?
    private var adapter: Int?
    private var incoming: Double?, used: Double?
    private var gainingSince: Date?
    private var almostEmptyAt: Date?

    /// - Parameter wattHours: what is left in the battery, for the time left
    ///   before the level itself shows a pace.
    mutating func add(percent: Int, isPluggedIn: Bool, adapterWatts: Int?, flow: PowerFlow?, wattHours: Double?, now: Date) -> ChargeFall? {
        guard isPluggedIn else { self = FallWatch(); return nil }
        // Another charger, or a long sleep, is a new story.
        if let seen, now.timeIntervalSince(seen) > Self.memory || now < seen { self = FallWatch() }
        if let adapterWatts, let adapter, adapterWatts != adapter { self = FallWatch() }
        adapter = adapterWatts ?? adapter

        let before = seen ?? now, gap = now.timeIntervalSince(before)
        seen = now
        if let flow, let given = flow.incoming, !flow.isMeasuring {
            let share = 1 - exp(-gap / 300)
            incoming = incoming.map { $0 + (given - $0) * share } ?? given
            used = used.map { $0 + (flow.used - $0) * share } ?? flow.used
            gainingSince = given - flow.used > 1.5 ? gainingSince ?? now : nil
        } else if flow == nil { incoming = nil; used = nil; gainingSince = nil }

        guard let first = marks.first, let last = marks.last else { restart(percent, now); return nil }
        if percent >= first.percent || percent >= last.percent + 2 { restart(percent, now); return nil }
        // Gaining for a while, though the level does not show it yet.
        if let g = gainingSince, now.timeIntervalSince(g) >= Self.settled, last.at < g { restart(percent, now); return nil }
        // It has held for half an hour, so it is not falling now. Near empty
        // that is no comfort: there it has to rise first.
        if percent == last.percent, last.percent > Self.almostEmpty, now.timeIntervalSince(last.at) >= Self.memory { restart(percent, now); return nil }
        if percent < last.percent {
            // The fall begins when the level first gives way, not when it got there.
            if marks.count == 1 { marks[0].at = first.percent - percent == 1 ? now : before }
            marks.append(Mark(at: now, percent: percent))
        }

        let start = marks[0], low = marks[marks.count - 1].percent, fallen = start.percent - low
        if !isFalling {
            // Without readings only the level can tell, so it has to say more.
            let short = incoming.flatMap { i in used.map { $0 > i } }, blind = flow == nil
            let needed = low <= Self.almostEmpty ? (blind ? 2 : 1) : (blind ? 5 : 3)
            isFalling = low <= Self.quietAbove && fallen >= needed && now.timeIntervalSince(start.at) >= 180 && (blind || short == true)
        }
        guard isFalling else { return nil }
        if low <= Self.almostEmpty, almostEmptyAt == nil { almostEmptyAt = now }
        return ChargeFall(since: start.at, from: start.percent, low: low, minutesLeft: minutesLeft(wattHours, now), incoming: incoming, used: used, almostEmptyAt: almostEmptyAt)
    }

    private mutating func restart(_ percent: Int, _ now: Date) {
        marks = [Mark(at: now, percent: percent)]; isFalling = false; gainingSince = nil; almostEmptyAt = nil
    }

    /// From the drops of the last 10 minutes, or the last three when those took
    /// longer. On a real afternoon that came closest; looking further back
    /// promised too much, because the fall sped up with the work.
    private func minutesLeft(_ wattHours: Double?, _ now: Date) -> Int? {
        // A new lowest level means the battery was right between two points.
        let edges = marks.enumerated().map { (at: $1.at, level: Double($0 == 0 ? $1.percent : $1.percent + 1)) }
        let end = edges[edges.count - 1], base = edges.last { now.timeIntervalSince($0.at) >= Self.pace && $0.level - end.level >= 3 } ?? edges[0]
        if base.level - end.level >= 2, end.at > base.at {
            // No new drop for longer than usual means it has slowed down.
            let pace = min((base.level - end.level) / end.at.timeIntervalSince(base.at), (base.level - end.level + 1) / now.timeIntervalSince(base.at))
            let level = max(Double(marks[marks.count - 1].percent), end.level - pace * now.timeIntervalSince(end.at))
            return Self.rounded(level / pace / 60)
        }
        if let wattHours, let used, let incoming, used - incoming >= 1 { return Self.rounded(wattHours / (used - incoming) * 60) }
        return nil
    }
    private static func rounded(_ minutes: Double) -> Int? {
        guard minutes.isFinite, minutes < 24 * 60 else { return nil }
        return minutes < 5 ? max(1, Int(minutes)) : Int((minutes / 5).rounded()) * 5
    }

    // MARK: Across a restart

    private static let key = "battery.fall"
    static func load(_ store: UserDefaults?) -> FallWatch {
        store?.data(forKey: key).flatMap { try? JSONDecoder().decode(FallWatch.self, from: $0) } ?? FallWatch()
    }
    func save(_ store: UserDefaults?) {
        guard let store else { return }
        if marks.isEmpty { store.removeObject(forKey: Self.key) } else if let d = try? JSONEncoder().encode(self) { store.set(d, forKey: Self.key) }
    }
}

enum ChargerAdvice {
    private static let sizes = [30, 35, 45, 60, 70, 96, 140]
    /// The smallest common charger with room to spare, or nil when none is
    /// bigger than what is plugged in.
    static func watts(using used: Double, have: Int?) -> Int? {
        sizes.first { Double($0) >= used * 1.15 && $0 > have ?? 0 }
    }
}
