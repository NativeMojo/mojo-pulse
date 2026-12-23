import Foundation

/// Observable cache of recent incidents pulled from `Database`. Sits between
/// the DB (source of truth) and the UI (SwiftUI views) so that:
///
///   - SwiftUI can bind to `@Published var recent` without touching SQL.
///   - We can refresh on explicit events (popover opens, engine closes an
///     incident) rather than polling every frame.
///   - When the DB is unavailable (optional) the store still renders — it
///     just renders an empty list, no error UI needed.
///
/// We maintain two published slices: `recent` (short list for the popover's
/// inline section) and `all` (the longer list shown in the full history
/// window). The longer one is read only while that window is open: this runs
/// on every change to the log, and the popover needs just a handful of rows.
@MainActor
final class HistoryStore: ObservableObject {
    @Published private(set) var recent: [IncidentRecord] = []
    @Published private(set) var all: [IncidentRecord] = []

    /// How many items to show in the popover's Recent activity screen.
    private let popoverLimit = 10

    /// How many items to materialize in the full history window: months at a
    /// normal rate, weeks on the noisiest Mac we've seen. Beyond this we'd want
    /// a paginated query.
    static let fullLimit = 5000

    /// True while the history window is open.
    var loadsFullLog = false {
        didSet {
            guard loadsFullLog != oldValue else { return }
            if loadsFullLog { refresh() } else { all = [] }
        }
    }

    private let database: Database?

    init(database: Database?) {
        self.database = database
    }

    /// Re-read from the DB. Cheap (single indexed query), safe to call on
    /// every popover open or incident state change.
    func refresh() {
        guard let database else {
            recent = []
            all = []
            return
        }
        do {
            let rows = try database.fetchRecentIncidents(limit: loadsFullLog ? Self.fullLimit : popoverLimit)
            if loadsFullLog { all = rows }
            recent = Array(rows.prefix(popoverLimit))
        } catch {
            NSLog("MojoPulse: fetchRecentIncidents failed: \(error)")
            // Leave the current caches in place — stale data beats an
            // empty panel flicker if the DB hiccups momentarily.
        }
    }
}
