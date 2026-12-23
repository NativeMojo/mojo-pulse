import Foundation
@testable import MojoPulse

let t0 = Date(timeIntervalSince1970: 1_800_000_000)

/// Signals with everything quiet except what a test sets.
func signals(
    at offset: TimeInterval = 0,
    reachability: ReachabilityMonitor.State = .online,
    system: SystemSnapshot = .empty,
    wifi: WiFiSnapshot = .initial,
    security: SecuritySnapshot = .empty,
    processes: ProcessSnapshot = .empty,
    events: SystemEventsSnapshot = .empty
) -> Signals {
    Signals(timestamp: t0.addingTimeInterval(offset), thermalState: .nominal, reachability: reachability,
            system: system, wifi: wifi, security: security, processes: processes, events: events,
            lan: .empty, connections: .empty, sentinel: .empty, safety: nil)
}

func security(
    suspects: [TrustFinding] = [], listeners: [ListenerItem] = [], startup: [PersistenceItem] = []
) -> SecuritySnapshot {
    var s = SecuritySnapshot.empty
    s.scanned = true
    s.suspectProcesses = suspects
    s.unexpectedListeners = listeners
    s.newPersistenceItems = startup
    return s
}

func suspect(
    _ name: String, path: String, command: String? = nil, script: String? = nil, pid: Int = 100,
    signals: [TrustSignal] = [.adhoc, .suspiciousPath("Running from a temporary folder.")]
) -> TrustFinding {
    let command = command ?? path
    return TrustFinding(
        key: path, name: name, path: path, bundleID: nil, signer: "Ad-hoc", signerShort: "Ad-hoc",
        teamID: nil, notarized: false, signals: signals, hasNetwork: false, firstSeen: nil,
        pid: pid, command: command, ignoreKey: command,
        groupKey: ToolIdentity.suspectKey(name: name, path: path, command: command, scriptPath: script,
                                          bundleID: nil, projectRoot: { _ in nil }),
        scriptPath: script)
}

/// Records what the engine would have written to the database.
@MainActor
final class RecordingPersistence: IncidentPersistence {
    var started: [Incident] = []
    var reopened: [Incident] = []
    var closed: [UUID] = []
    func incidentStarted(_ incident: Incident) { started.append(incident) }
    func incidentUpdated(_ incident: Incident) {}
    func incidentReopened(_ incident: Incident) { reopened.append(incident) }
    func incidentClosed(id: UUID, endedAt: Date) { closed.append(id) }
}

/// An engine around one detector, with what it logged and announced.
@MainActor
final class Bench {
    let feedback = InMemoryFeedbackStore()
    let log = RecordingPersistence()
    private(set) var engine: DetectorEngine!
    private(set) var opened: [Incident] = []
    private(set) var escalated: [Incident] = []

    init(_ detectors: [Detector] = [], multi: (@escaping IgnoreCheck) -> [MultiDetector] = { _ in [] }) {
        let feedback = feedback
        let ignored: IgnoreCheck = { feedback.isSuppressed(signature: $0, evidenceAt: nil, now: $1) }
        engine = DetectorEngine(detectors: detectors, multiDetectors: multi(ignored),
                                feedback: feedback, persistence: log)
        engine.onIncidentOpened = { [weak self] in self?.opened.append($0) }
        engine.onIncidentEscalated = { [weak self] in self?.escalated.append($0) }
    }

    @discardableResult
    func tick(_ s: Signals) -> [Incident] {
        engine.tick(signals: s)
        return engine.activeIncidents
    }
}
