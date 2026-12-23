import Foundation
import Testing
@testable import MojoPulse

/// Proposes whatever the test sets.
@MainActor
private final class Stub: Detector {
    let id = "stub"
    var next: Incident?
    func evaluate(signals: Signals) -> Incident? { next }

    static func incident(_ severity: IncidentSeverity = .watch, items: String? = nil,
                         reopen: TimeInterval = 0) -> Incident {
        Incident(category: .cpu, severity: severity, detectorID: "stub", templateKey: "cpu.sustained.watch",
                 context: items.map { [Incident.ContextKey.content: $0] } ?? [:],
                 signature: "stub:x", startedAt: t0, reopenWindow: reopen)
    }
}

@Suite @MainActor struct EngineTests {
    private let stub = Stub()
    private func bench() -> Bench { Bench([stub]) }

    @Test func comingBackInsideTheWindowContinuesTheSameEvent() {
        let bench = bench()
        stub.next = Stub.incident(reopen: 600)
        let id = bench.tick(signals())[0].id
        stub.next = nil
        #expect(bench.tick(signals(at: 10)).isEmpty)
        stub.next = Stub.incident(reopen: 600)
        #expect(bench.tick(signals(at: 500))[0].id == id)
        #expect(bench.opened.count == 1)
        #expect(bench.log.reopened.map(\.id) == [id])
    }

    @Test func comingBackLaterIsANewEvent() {
        let bench = bench()
        stub.next = Stub.incident(reopen: 600)
        let id = bench.tick(signals())[0].id
        stub.next = nil
        bench.tick(signals(at: 10))
        stub.next = Stub.incident(reopen: 600)
        #expect(bench.tick(signals(at: 700))[0].id != id)
        #expect(bench.opened.count == 2)
    }

    @Test func turningRedIsAnnouncedOnce() {
        let bench = bench()
        for (i, severity) in [IncidentSeverity.watch, .issue, .watch, .issue].enumerated() {
            stub.next = Stub.incident(severity)
            bench.tick(signals(at: TimeInterval(i * 5)))
        }
        #expect(bench.opened.count == 1)
        #expect(bench.escalated.count == 1)
    }

    @Test("A dismissed list stays dismissed until something new is on it")
    func dismissedList() {
        let bench = bench()
        stub.next = Stub.incident(items: "a,b")
        bench.engine.recordFeedback(.dismissed, for: bench.tick(signals())[0], now: t0)

        let month: TimeInterval = 30 * 86_400
        #expect(bench.tick(signals(at: month)).isEmpty)
        stub.next = Stub.incident(items: "a")
        #expect(bench.tick(signals(at: month)).isEmpty)
        stub.next = Stub.incident(items: "a,c")
        #expect(bench.tick(signals(at: month)).count == 1)
    }

    @Test("An ongoing condition with no list is mentioned again after a day")
    func dismissedCondition() {
        let bench = bench()
        stub.next = Stub.incident()
        bench.engine.recordFeedback(.dismissed, for: bench.tick(signals())[0], now: t0)
        #expect(bench.tick(signals(at: 3600)).isEmpty)
        #expect(bench.tick(signals(at: 25 * 3600)).count == 1)
    }

    @Test func dismissingEndsTheReopenWindow() {
        let bench = bench()
        stub.next = Stub.incident(items: "a", reopen: 600)
        bench.engine.recordFeedback(.dismissed, for: bench.tick(signals())[0], now: t0)
        stub.next = Stub.incident(items: "b", reopen: 600)
        bench.tick(signals(at: 5))
        #expect(bench.opened.count == 2)
    }
}

@Suite @MainActor struct StartupItemTests {
    private func item(_ fingerprint: String) -> PersistenceItem {
        PersistenceItem(key: "LaunchAgents|x.plist", label: "x", path: "/x", location: "LaunchAgents",
                        fingerprint: fingerprint)
    }

    @Test("A dismissed startup item returns only when it runs something else")
    func staysDismissed() {
        let bench = Bench(multi: { _ in [PersistenceChangeDetector()] })
        let v1 = ToolIdentity.launchFingerprint(program: "/Apps/X-1.2/run", arguments: ["/Apps/X-1.2/run", "--bg"])
        let v2 = ToolIdentity.launchFingerprint(program: "/Apps/X-1.3/run", arguments: ["/Apps/X-1.3/run", "--bg"])
        let other = ToolIdentity.launchFingerprint(program: "/tmp/evil", arguments: ["/tmp/evil"])

        let card = bench.tick(signals(security: security(startup: [item(v1)])))[0]
        bench.engine.recordFeedback(.dismissed, for: card, now: t0)
        #expect(bench.tick(signals(at: 90 * 86_400, security: security(startup: [item(v2)]))).isEmpty)
        #expect(bench.tick(signals(at: 90 * 86_400, security: security(startup: [item(other)]))).count == 1)
    }
}

@Suite @MainActor struct DatabaseTests {
    private func withDatabase(_ body: (Database) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pulse-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(Database.open(at: dir.appendingPathComponent("test.sqlite3")))
    }

    private func incident() -> Incident {
        Incident(category: .security, severity: .watch, detectorID: "d", templateKey: "security.suspectProcess",
                 context: ["name": "tool", Incident.ContextKey.exactSignature: "\(SuspectSignature.exactPrefix)abc"],
                 signature: "security:suspect:tool:xyz", startedAt: t0)
    }

    @Test func reopeningClearsTheEndTime() throws {
        try withDatabase { db in
            let i = incident()
            db.incidentStarted(i)
            db.incidentClosed(id: i.id, endedAt: t0.addingTimeInterval(60))
            let none = try db.fetchOpenIncidents()
            #expect(none.isEmpty)
            db.incidentReopened(i)
            let open = try db.fetchOpenIncidents().map(\.id)
            #expect(open == [i.id])
        }
    }

    @Test func severityChangeKeepsTheMatchingTemplate() throws {
        try withDatabase { db in
            let i = incident()
            db.incidentStarted(i)
            db.incidentUpdated(Incident(id: i.id, category: i.category, severity: .issue, detectorID: "d",
                                        templateKey: "cpu.sustained.issue", signature: i.signature, startedAt: t0))
            let row = try db.fetchIncident(signature: i.signature)
            #expect(row?.templateKey == "cpu.sustained.issue")
        }
    }

    @Test("Ignores survive a restart, and an exact-command one can still be labelled")
    func ignoresPersist() throws {
        try withDatabase { db in
            let i = incident()
            db.incidentStarted(i)
            let exact = try #require(i.exactSignature)
            DatabaseFeedbackStore(database: db).record(.mutedForever, signature: exact, evidenceAt: nil, now: t0)

            let restarted = DatabaseFeedbackStore(database: db)
            #expect(restarted.isSuppressed(signature: exact, evidenceAt: nil, now: t0.addingTimeInterval(86_400)))
            #expect(restarted.activeSuppressions(now: t0).first?.record?.context["name"] == "tool")
        }
    }
}
