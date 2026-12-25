import Foundation

// MARK: - Detector protocol

/// A detector is a pure(-ish) function from `Signals` to "does this condition
/// currently hold?". It owns no timers and no UI — the engine ticks it, it
/// returns either an Incident (or nil), and the engine handles dedup /
/// persistence / mute-list suppression.
///
/// Detectors MAY keep internal state (e.g. rolling windows, streaks) across
/// ticks, but that state should be a function of signals they've been given,
/// not wall-clock time — so they remain deterministic and unit-testable.
///
/// Why `evaluate` returns a *proposed* Incident rather than an `IncidentEvent`:
/// two back-to-back ticks detecting the same condition should collapse into
/// one incident record with a preserved `startedAt`. That's the engine's job,
/// not the detector's. The detector just says "this thing is happening right
/// now" and provides a stable `signature` so the engine can recognize the
/// same thing across ticks.
@MainActor
protocol Detector: AnyObject {
    /// Stable identifier used in incident signatures and feedback matching.
    /// Must not change across app restarts.
    var id: String { get }

    /// Examine the current signals and return a proposed Incident if the
    /// detector's condition is currently true, or nil otherwise.
    ///
    /// The returned Incident's `signature` must be stable across ticks for
    /// the same underlying condition — that's how the engine dedupes.
    func evaluate(signals: Signals) -> Incident?
}

/// Like `Detector`, but for conditions that can hold for *many distinct items
/// at once* — e.g. several unsigned apps running, or several unexpected
/// network listeners. Each returned Incident gets its own stable per-item
/// signature, so the user can "Always ignore this" one specific item without
/// silencing the others (the per-signature suppression in FeedbackStore does
/// the rest). A single-incident `Detector` can't express that because it
/// returns at most one proposal per tick.
@MainActor
protocol MultiDetector: AnyObject {
    var id: String { get }
    func evaluateAll(signals: Signals) -> [Incident]
}

// MARK: - DetectorEngine

/// Orchestrates a set of detectors and turns their per-tick opinions into a
/// coherent stream of *incidents with identity*.
///
/// Responsibilities:
///
///   1. Dedup across ticks. If detector X emits the same signature on tick
///      T and tick T+1, that's one incident, not two — and `startedAt`
///      is preserved.
///
///   2. Close-out. If a detector emitted an incident on tick T but not on
///      tick T+1, the engine marks that incident `endedAt = now`.
///
///   3. Suppression from feedback. Before surfacing a new incident, the
///      engine checks the feedback history for that signature. If the user
///      recently said "mute 1h" or "mute forever", we swallow it silently.
///      This is what makes the app *learn*: the user's dismissals literally
///      change what they see.
///
///   4. Emitting a single `activeIncidents` snapshot for the UI. The UI
///      never sees raw detector output — it sees the curated, deduped,
///      suppression-filtered list.
/// Narrow persistence hook for DetectorEngine. Kept as a protocol so the
/// engine can be unit-tested without a real Database handle, and so we can
/// later swap in a write-buffering layer if insert-per-tick ever becomes
/// a bottleneck (it won't at 5 s cadence, but the seam is free).
@MainActor
protocol IncidentPersistence: AnyObject {
    func incidentStarted(_ incident: Incident)
    /// Persist a change to an incident that's already open (severity/context),
    /// without altering its id or startedAt.
    func incidentUpdated(_ incident: Incident)
    /// Mark a closed incident open again: the same condition came back inside
    /// its re-open window.
    func incidentReopened(_ incident: Incident)
    func incidentClosed(id: UUID, endedAt: Date)
}

@MainActor
final class DetectorEngine: ObservableObject {
    @Published private(set) var activeIncidents: [Incident] = []

    /// Called whenever `activeIncidents` changes materially (new incident,
    /// closed incident, severity change). UI/menu-bar subscribe via this
    /// instead of polling the published property from non-SwiftUI contexts.
    var onChange: (() -> Void)?

    /// Called whenever the historical log changes (new incident opens, or an
    /// incident closes). UI uses this to refresh the "Recent events" view
    /// without having to poll the DB.
    var onHistoryChange: (() -> Void)?
    /// A signature was allowed for good, or that was undone.
    var onAllowed: ((_ signature: String, _ allowed: Bool) -> Void)?

    /// Called exactly once per genuinely *new* incident (the same place we
    /// log the opening to persistence), not on every tick the condition
    /// holds. NotificationManager subscribes here to fire a single banner per
    /// distinct incident rather than spamming on every re-evaluation.
    var onIncidentOpened: ((Incident) -> Void)?

    /// Called the first time an already-open incident turns red. At most once
    /// per incident, however often its severity moves.
    var onIncidentEscalated: ((Incident) -> Void)?

    private let detectors: [Detector]
    private let multiDetectors: [MultiDetector]
    private let feedback: FeedbackStore
    private let persistence: IncidentPersistence?
    /// Decides what is worth telling. Without one, everything is.
    private let judge: AlertJudge?
    /// What this Mac's alerts were before.
    let memory: AlertMemory

    /// Active incidents keyed by signature. This is the source of truth;
    /// `activeIncidents` is recomputed from it on every tick.
    private var bySignature: [String: Incident] = [:]

    /// Signatures resumed from a prior session (incidents that were still open
    /// when the app last quit). They're protected from close-out until this
    /// deadline so async collectors (security, events, processes) have time to
    /// re-confirm them on first scan — otherwise an ongoing condition would be
    /// closed on the first tick and re-created as a duplicate history row.
    private var resumeGraceUntil: [String: Date] = [:]

    /// Incidents that closed on their own and may still come back as themselves
    /// (see `Incident.reopenWindow`). In-memory: a restart starts fresh.
    private var recentlyClosed: [String: (incident: Incident, closedAt: Date)] = [:]

    /// Incidents that have been red at some point, so an escalation is reported
    /// once.
    private var reportedRed: Set<UUID> = []

    init(
        detectors: [Detector],
        multiDetectors: [MultiDetector] = [],
        feedback: FeedbackStore,
        persistence: IncidentPersistence? = nil,
        judge: AlertJudge? = nil,
        memory: AlertMemory? = nil
    ) {
        self.detectors = detectors
        self.multiDetectors = multiDetectors
        self.feedback = feedback
        self.persistence = persistence
        self.judge = judge
        self.memory = judge?.memory ?? memory ?? AlertMemory()
    }

    /// Adopt incidents that were still open when the app last quit, so an
    /// ongoing condition (an exposed listener, firewall off, …) continues as
    /// the *same* incident across a restart instead of being closed and
    /// re-logged as a fresh duplicate. Call once before the first tick. Each
    /// resumed signature is protected from close-out for `graceSeconds` so the
    /// detectors that read async snapshots can re-confirm it; anything not
    /// re-confirmed by then is genuinely over and gets closed normally.
    func resume(_ incidents: [Incident], graceSeconds: TimeInterval = 90) {
        guard !incidents.isEmpty else { return }
        let until = Date().addingTimeInterval(graceSeconds)
        for incident in incidents {
            bySignature[incident.signature] = incident
            resumeGraceUntil[incident.signature] = until
            judge?.resumed(incident, at: Date())
            if incident.isLoud { reportedRed.insert(incident.id) }
        }
        activeIncidents = shown()
        onChange?()
    }

    /// What the user is told about, the loudest first.
    private func shown() -> [Incident] {
        bySignature.values.filter { judge == nil || $0.context[Incident.ContextKey.told] != nil }.sorted { a, b in
            if a.severity != b.severity { return a.severity > b.severity }
            return a.startedAt < b.startedAt
        }
    }

    /// `proposed` with the judge's decision on it. nil when it is an event that
    /// was already logged under another name.
    private func judged(_ proposed: Incident, known: Incident?, now: Date) -> Incident? {
        guard let judge else { return proposed }
        var context = proposed.context
        // What was already decided or done stays with the event.
        for k in Incident.ContextKey.kept { if let v = known?.context[k] { context[k] = v } }
        func with(_ c: [String: String]) -> Incident {
            Incident(id: known?.id ?? proposed.id, category: proposed.category, severity: proposed.severity, detectorID: proposed.detectorID,
                     templateKey: proposed.templateKey, context: c, signature: proposed.signature,
                     startedAt: known?.startedAt ?? proposed.startedAt, reopenWindow: proposed.reopenWindow)
        }
        let verdict = judge.verdict(for: with(context), now: now)
        // Once told, it stays told until it is over.
        let told = context[Incident.ContextKey.told] != nil
        switch verdict {
        case .drop: return nil
        case .tell(let notes):
            context.merge(notes) { $1 }
            context[Incident.ContextKey.told] = "1"
        case .quiet(let why, let notes):
            context.merge(notes) { $1 }
            if !told { context[Incident.ContextKey.quiet] = why.rawValue }
        }
        return with(context)
    }

    private func isTold(_ i: Incident) -> Bool { judge == nil || i.context[Incident.ContextKey.told] != nil }

    /// Everything about to be logged as over, with how long it really went on.
    private func logClosed(_ i: Incident, at now: Date) {
        if let busy = judge?.busy(i.id), i.endedAt == nil {
            var context = i.context
            context[Incident.ContextKey.busy] = String(Int(busy))
            persistence?.incidentUpdated(Incident(id: i.id, category: i.category, severity: i.severity, detectorID: i.detectorID, templateKey: i.templateKey,
                                                  context: context, signature: i.signature, startedAt: i.startedAt, reopenWindow: i.reopenWindow))
        }
        persistence?.incidentClosed(id: i.id, endedAt: now)
        judge?.closed(i, at: now)
    }

    /// The user used one of the alert's buttons to fix it. Kept with the alert, so
    /// the next one can say what helped.
    func did(_ act: String, about signature: String, now: Date = Date()) {
        guard judge != nil, let i = bySignature[signature] else { return }
        var context = i.context
        context[Incident.ContextKey.did] = act
        context[Incident.ContextKey.didAt] = String(Int(now.timeIntervalSince1970))
        let next = Incident(id: i.id, category: i.category, severity: i.severity, detectorID: i.detectorID, templateKey: i.templateKey,
                            context: context, signature: i.signature, startedAt: i.startedAt, reopenWindow: i.reopenWindow)
        bySignature[signature] = next
        persistence?.incidentUpdated(next)
        judge?.updated(next)
        activeIncidents = shown()
    }

    /// Run one pass over all detectors with the given signals. Call this
    /// from SignalAggregator on each tick (and on event-driven wakeups).
    func tick(signals: Signals) {
        var seenSignatures = Set<String>()
        var historyDirty = false

        // Shared handling for one proposed incident, whether it came from a
        // single-shot Detector or a per-item MultiDetector. Captures the two
        // mutable locals above so the dedup bookkeeping is identical for both.
        func consider(_ found: Incident) {
            var proposed = found
            // Suppress if the user has told us to shut up about this exact
            // signature — a snooze/ignore rule, or a Dismiss acknowledgment.
            // Evidence newer than the acknowledgment (a fresh crash report)
            // pierces a Dismiss and re-alerts; explicit mutes are never pierced.
            if feedback.isSuppressed(signature: proposed.signature,
                                     evidenceAt: proposed.evidenceAt,
                                     now: signals.timestamp) {
                return
            }
            // Dismissed as a list: quiet while every item on it is one the user
            // already dismissed.
            let keys = proposed.contentKeys
            if !keys.isEmpty, keys.allSatisfy({
                feedback.isSuppressed(signature: Self.contentSignature(proposed.signature, $0),
                                      evidenceAt: nil, now: signals.timestamp)
            }) { return }

            let closedLately = recentlyClosed[proposed.signature].flatMap {
                signals.timestamp.timeIntervalSince($0.closedAt) <= proposed.reopenWindow ? $0.incident : nil
            }
            guard let decided = judged(proposed, known: bySignature[proposed.signature] ?? closedLately, now: signals.timestamp) else { return }
            proposed = decided
            let told = isTold(proposed)

            seenSignatures.insert(proposed.signature)

            if let existing = bySignature[proposed.signature] {
                // Same condition still holding (or a resumed one just
                // re-confirmed). Preserve startedAt + id; refresh severity and
                // context in case they've changed.
                resumeGraceUntil.removeValue(forKey: proposed.signature)
                let refreshed = Incident(
                    id: existing.id,
                    category: proposed.category,
                    severity: proposed.severity,
                    detectorID: proposed.detectorID,
                    templateKey: proposed.templateKey,
                    context: proposed.context,
                    signature: proposed.signature,
                    startedAt: existing.startedAt,
                    endedAt: nil,
                    reopenWindow: proposed.reopenWindow
                )
                bySignature[proposed.signature] = refreshed
                // Persist material changes to an already-open incident — a
                // crash count climbing (1 → 3), a severity escalation, updated
                // context — so the stored row and any post-restart resume show
                // the latest state instead of freezing at first detection.
                if existing.severity != proposed.severity || existing.context != proposed.context {
                    persistence?.incidentUpdated(refreshed)
                    judge?.updated(refreshed)
                    historyDirty = true
                }
                // It was kept quiet, and now it matters.
                if told, !isTold(existing), existing.context[Incident.ContextKey.quiet] != nil {
                    if refreshed.isLoud { reportedRed.insert(refreshed.id) }
                    onIncidentOpened?(refreshed)
                } else if told { reportIfNewlyLoud(refreshed, was: existing) }
            } else if let prior = recentlyClosed.removeValue(forKey: proposed.signature),
                      signals.timestamp.timeIntervalSince(prior.closedAt) <= proposed.reopenWindow {
                // Back within its window: the same event continuing. Same row,
                // same start, no second notification.
                let reopened = Incident(
                    id: prior.incident.id,
                    category: proposed.category,
                    severity: proposed.severity,
                    detectorID: proposed.detectorID,
                    templateKey: proposed.templateKey,
                    context: proposed.context,
                    signature: proposed.signature,
                    startedAt: prior.incident.startedAt,
                    reopenWindow: proposed.reopenWindow
                )
                bySignature[proposed.signature] = reopened
                persistence?.incidentReopened(reopened)
                judge?.opened(reopened)
                historyDirty = true
                if told, !isTold(prior.incident) {
                    if reopened.isLoud { reportedRed.insert(reopened.id) }
                    onIncidentOpened?(reopened)
                } else if told { reportIfNewlyLoud(reopened, was: prior.incident) }
            } else {
                // New incident. Adopt it and log the opening to persistence.
                bySignature[proposed.signature] = proposed
                persistence?.incidentStarted(proposed)
                judge?.opened(proposed)
                if told {
                    if proposed.isLoud { reportedRed.insert(proposed.id) }
                    onIncidentOpened?(proposed)
                }
                historyDirty = true
            }
        }

        for detector in detectors {
            if let proposed = detector.evaluate(signals: signals) { consider(proposed) }
        }
        for detector in multiDetectors {
            for proposed in detector.evaluateAll(signals: signals) { consider(proposed) }
        }

        // Close out anything we *used* to see but no longer do — except
        // resumed incidents still inside their grace window (their detector
        // may not have re-scanned yet).
        for (sig, incident) in bySignature where !seenSignatures.contains(sig) {
            if let until = resumeGraceUntil[sig], until > signals.timestamp { continue }
            resumeGraceUntil.removeValue(forKey: sig)
            bySignature.removeValue(forKey: sig)
            logClosed(incident, at: signals.timestamp)
            if incident.reopenWindow > 0 { recentlyClosed[sig] = (incident, signals.timestamp) } else { judge?.forget(incident.id) }
            historyDirty = true
        }
        for (sig, closed) in recentlyClosed where signals.timestamp.timeIntervalSince(closed.closedAt) > closed.incident.reopenWindow {
            recentlyClosed[sig] = nil
            judge?.forget(closed.incident.id)
        }
        if !reportedRed.isEmpty {
            reportedRed.formIntersection(bySignature.values.map(\.id) + recentlyClosed.values.map(\.incident.id))
        }

        // Publish. Sort by severity desc, then startedAt asc, so the loudest
        // thing always shows at the top and same-severity items stay stable.
        let list = shown()
        if list != activeIncidents {
            activeIncidents = list
            onChange?()
        }
        if historyDirty {
            onHistoryChange?()
        }
    }

    private func reportIfNewlyLoud(_ incident: Incident, was: Incident) {
        guard incident.isLoud, !was.isLoud,
              reportedRed.insert(incident.id).inserted else { return }
        onIncidentEscalated?(incident)
    }

    /// The suppression row for one dismissed item of a list-shaped condition.
    private static func contentSignature(_ signature: String, _ key: String) -> String {
        "\(signature)#\(key)"
    }

    /// Active mute rules, for the "manage ignored items" panel.
    func activeSuppressions(now: Date = Date()) -> [SuppressionEntry] {
        feedback.activeSuppressions(now: now)
    }

    /// Lift a mute rule. The next tick re-surfaces the incident if its condition
    /// still holds, so the user starts seeing it again right away.
    func unmute(signature: String) {
        feedback.removeSuppression(signature: signature)
        onAllowed?(signature, false)
    }

    /// Permanently ignore a signature from anywhere — including a *historical*
    /// record whose condition already ended (the live card was the only way to
    /// set rules before, which left fast-closing events like connection notes
    /// un-ignorable). If the same condition is active right now, its card
    /// closes immediately, exactly like ignoring it there.
    func muteForever(signature: String, now: Date = Date()) {
        applyFeedback(.mutedForever, signature: signature, now: now)
    }

    /// Permanently ignore only the command behind a grouped card. The card
    /// closes now and comes back on the next tick if other commands in its
    /// group still qualify. Falls back to the whole signature when the event
    /// isn't about a command.
    func muteExactCommand(of record: IncidentRecord, now: Date = Date()) {
        guard let exact = record.exactSignature else {
            muteForever(signature: record.signature, now: now)
            return
        }
        feedback.record(.mutedForever, signature: exact, evidenceAt: nil, now: now)
        close(signature: record.signature, now: now, canReopen: true)
    }

    /// Which explicit mute rule (snooze / always ignore) covers a record, if
    /// any: the whole tool or condition, or just this command. Lets the history
    /// views show "you're already ignoring this" instead of offering the same
    /// action twice. Dismissals don't count: they're "seen it", not a rule.
    enum MuteScope { case signature, exactCommand }
    func muteScope(of record: IncidentRecord, now: Date = Date()) -> MuteScope? {
        if feedback.hasMuteRule(signature: record.signature, now: now) { return .signature }
        if let exact = record.exactSignature, feedback.hasMuteRule(signature: exact, now: now) { return .exactCommand }
        return nil
    }

    /// Lift every mute rule covering a record.
    func unmute(_ record: IncidentRecord) {
        unmute(signature: record.signature)
        if let exact = record.exactSignature { unmute(signature: exact) }
    }

    /// Record any feedback by signature — the card vocabulary (dismiss, snooze,
    /// always ignore) from surfaces that hold a record rather than a live
    /// incident (the event detail window, history). Routes through the live
    /// incident when one is active so mutes/dismissals close its card
    /// immediately. `evidenceAt` anchors a Dismiss so only newer evidence
    /// re-alerts (pass the record's own evidence timestamp when you have one).
    func applyFeedback(_ fb: IncidentFeedback, signature: String, evidenceAt: Date? = nil, now: Date = Date()) {
        if let active = activeIncidents.first(where: { $0.signature == signature }) {
            recordFeedback(fb, for: active, now: now)
        } else {
            feedback.record(fb, signature: signature, evidenceAt: evidenceAt, now: now)
            judge?.answered(signature, fb, at: now)
            if fb == .mutedForever { onAllowed?(signature, true) }
        }
    }

    /// Record user feedback for a signature. Called by the UI when the user
    /// interacts with an incident card. Immediately removes the incident
    /// from the active list if it's a mute/dismiss action — instant
    /// gratification, no waiting for the next tick.
    func recordFeedback(_ fb: IncidentFeedback, for incident: Incident, now: Date = Date()) {
        let keys = incident.contentKeys
        if fb == .dismissed, !keys.isEmpty {
            // Acknowledge each item, with no expiry: the card returns only when
            // something that isn't on this list shows up. (Any evidence date
            // makes a dismissal permanent — see FeedbackStore.record.)
            for key in keys {
                feedback.record(.dismissed, signature: Self.contentSignature(incident.signature, key),
                                evidenceAt: now, now: now)
            }
        } else {
            feedback.record(fb, signature: incident.signature, evidenceAt: incident.evidenceAt, now: now)
            if fb == .mutedForever { onAllowed?(incident.signature, true) }
        }
        judge?.answered(incident.signature, fb, at: now)

        switch fb {
        case .dismissed, .muted1h, .muted1d, .mutedForever:
            close(signature: incident.signature, now: now, canReopen: false)
        case .none, .confirmed:
            break
        }
    }

    /// Close an active incident because of something the user did.
    private func close(signature: String, now: Date, canReopen: Bool) {
        guard let removed = bySignature.removeValue(forKey: signature) else { return }
        if canReopen, removed.reopenWindow > 0 {
            recentlyClosed[signature] = (removed, now)
        } else {
            recentlyClosed.removeValue(forKey: signature)
        }
        // Close the persisted row too — from the historical log's
        // perspective the user interaction ends the incident just
        // as surely as the underlying condition lifting.
        logClosed(removed, at: now)
        activeIncidents = shown()
        onChange?()
        onHistoryChange?()
    }
}

// MARK: - Feedback store

/// In-memory feedback store with an interface matching what DetectorEngine
/// needs. A real implementation will persist to SQLite (see Database) so
/// mutes survive restart and we have a labeled dataset for future baseline
/// tuning. For MVP we keep the protocol narrow so we can swap backends.
@MainActor
protocol FeedbackStore: AnyObject {
    /// Whether the engine should swallow a proposal for this signature.
    /// `evidenceAt` is the timestamp of the newest evidence behind the proposal
    /// (the crash report's date, the panic's date, nil for ongoing conditions):
    /// a Dismiss acknowledgment is pierced by evidence newer than itself — the
    /// user acknowledged *those* reports, not future ones — while an explicit
    /// snooze/ignore rule always holds until it expires.
    func isSuppressed(signature: String, evidenceAt: Date?, now: Date) -> Bool

    /// Whether the signature has an explicit mute rule (snooze / always
    /// ignore). Dismiss acknowledgments don't count — this is what the
    /// "Ignoring" UI state reflects.
    func hasMuteRule(signature: String, now: Date) -> Bool

    /// Record a user action against a signature. For `.dismissed`, pass the
    /// incident's evidence timestamp (when it has one) so the acknowledgment
    /// can be anchored: with evidence it holds until something newer shows up;
    /// without, it quietly expires after a day (an ongoing condition that's
    /// still true tomorrow deserves a re-mention).
    func record(_ feedback: IncidentFeedback, signature: String, evidenceAt: Date?, now: Date)

    /// Currently-active mute rules, for the "manage ignored items" UI.
    /// Dismiss acknowledgments are not listed — they're not rules.
    func activeSuppressions(now: Date) -> [SuppressionEntry]

    /// Lift a mute rule immediately (delete it and drop any cached entry, so
    /// the very next `isSuppressed` check returns false).
    func removeSuppression(signature: String)
}

/// How long a Dismiss on an ongoing condition (no evidence timestamp) stays
/// quiet. Point-in-time events don't use this — their acknowledgment holds
/// until newer evidence pierces it.
let dismissRenagInterval: TimeInterval = 24 * 3600

/// Default in-memory implementation. One rule per signature: an expiry date,
/// plus — for Dismiss acknowledgments — when the user acknowledged, so newer
/// evidence can pierce. Explicit mutes have `ackedAt == nil`.
@MainActor
final class InMemoryFeedbackStore: FeedbackStore {
    private struct Rule {
        var until: Date
        var ackedAt: Date?
    }

    private var rules: [String: Rule] = [:]

    func isSuppressed(signature: String, evidenceAt: Date?, now: Date) -> Bool {
        guard let rule = rules[signature] else { return false }
        if rule.until <= now {
            rules.removeValue(forKey: signature)
            return false
        }
        if let acked = rule.ackedAt, let evidence = evidenceAt, evidence > acked {
            // Something new happened after the user said "got it" — re-alert.
            rules.removeValue(forKey: signature)
            return false
        }
        return true
    }

    func hasMuteRule(signature: String, now: Date) -> Bool {
        guard let rule = rules[signature] else { return false }
        return rule.ackedAt == nil && rule.until > now
    }

    func record(_ feedback: IncidentFeedback, signature: String, evidenceAt: Date?, now: Date) {
        switch feedback {
        case .muted1h:
            rules[signature] = Rule(until: now.addingTimeInterval(3600), ackedAt: nil)
        case .muted1d:
            rules[signature] = Rule(until: now.addingTimeInterval(24 * 3600), ackedAt: nil)
        case .mutedForever:
            rules[signature] = Rule(until: .distantFuture, ackedAt: nil)
        case .dismissed:
            let until = evidenceAt != nil ? Date.distantFuture : now.addingTimeInterval(dismissRenagInterval)
            rules[signature] = Rule(until: until, ackedAt: now)
        case .none, .confirmed:
            break
        }
    }

    func activeSuppressions(now: Date) -> [SuppressionEntry] {
        rules
            .filter { $0.value.ackedAt == nil && $0.value.until > now }
            .map { SuppressionEntry(signature: $0.key, until: $0.value.until, record: nil) }
            .sorted { $0.until < $1.until }
    }

    func removeSuppression(signature: String) {
        rules.removeValue(forKey: signature)
    }
}
