import Foundation
import Testing
@testable import MojoPulse

/// What this Mac would send, from a copy of its own history. Nothing is sent:
/// PULSE_COPY=/path/copy.sqlite3 swift test --skip-build --filter SharingLiveCheck
@Suite(.enabled(if: ProcessInfo.processInfo.environment["PULSE_COPY"] != nil)) @MainActor struct SharingLiveCheck {
    @Test func theListOfThisMac() async throws {
        let db = try Database.open(at: URL(fileURLWithPath: ProcessInfo.processInfo.environment["PULSE_COPY"]!)), memory = AlertMemory(database: db, defaults: nil), now = Date()
        for s in ShareCount.seen(memory, now: now) {
            let id = SoftwareID.read(s.path ?? OtherMacs.guess(s.name))
            print("LIVE", s.kind.rawValue, s.name, s.times, "|", s.path == nil ? "no path" : "path", "|", id ?? "-", "|", id.map(PublicApps.bundled.has) == true ? "public" : "stays")
        }
        struct Never: Error {}
        let o = OtherMacs(memory: memory, records: { since in try db.fetchRecentIncidents(limit: AlertMemory.limit).filter { $0.startedAt >= since } }, client: ShareClient(send: { _ in throw Never() }), defaults: nil)
        let t = Date(), list = try #require(await o.list())
        print("LIVE list in", Int(Date().timeIntervalSince(t) * 1000), "ms, kept", list.kept, list.week)
        for f in list.facts { print("LIVE   ", f.line) }
    }
}

/// The whole way there and back with made-up facts, against a MojoVerify on this Mac.
/// The real one only with PULSE_VERIFY_REAL=1 as well; what was sent is deleted at the end.
/// PULSE_VERIFY=http://127.0.0.1:PORT/api/tools swift test --skip-build --filter SharingServerCheck
@Suite(.enabled(if: ProcessInfo.processInfo.environment["PULSE_VERIFY"] != nil)) @MainActor struct SharingServerCheck {
    private final class Keys: ShareKeys, @unchecked Sendable {
        var key: String?
        func read() -> String? { key }
        func write(_ k: String) { key = k }
        func delete() { key = nil }
    }

    @Test func thereAndBack() async throws {
        let base = try #require(URL(string: ProcessInfo.processInfo.environment["PULSE_VERIFY"]!))
        try #require(["127.0.0.1", "localhost"].contains(base.host()) || ProcessInfo.processInfo.environment["PULSE_VERIFY_REAL"] == "1")
        let client = ShareClient(base: base), now = Date(), keys = Keys(), chrome = "EQHXZ8M8AV:com.google.Chrome"
        func rec(_ template: String, _ c: [String: String], _ sig: String) -> IncidentRecord {
            IncidentRecord(id: UUID(), signature: sig, category: .cpu, severity: .watch, detectorID: template, templateKey: template, startedAt: now.addingTimeInterval(-86_400), endedAt: now.addingTimeInterval(-85_800), context: c)
        }
        // Every kind of app fact, and every kind of answer there is.
        let kinds = ["cpu.runaway", "cpu.sustained.watch", "network.offline", "security.unexpectedListener", "security.suspectProcess", "security.persistenceNew", "network.connNewCountry", "security.connFlagged", "security.insecureWifi", "security.riskyNetwork.arp",
                     "event.crash", "event.panic", "battery.low", "disk.low", "event.diskFailing", "system.updatesPending", "security.sipOff", "security.exposedService", "network.lan.newDevice", "ai.new"]
        #expect(Set(kinds.compactMap(ShareAbout.init(template:))).count == ShareAbout.allCases.count)
        let records = [rec("cpu.runaway", ["name": "Google Chrome"], "cpu:runaway:Google Chrome"), rec("event.crash", ["app": "Google Chrome"], "crash:x"), rec("memory.warn", ["topMemory": "Google Chrome"], "load")] + kinds.map { rec($0, [:], "sig.\($0)") }
        let said = Dictionary(uniqueKeysWithValues: kinds.enumerated().map { ("sig.\($1)", [AlertMemory.Answer(feedback: $0 % 2 == 0 ? .dismissed : .mutedForever, at: now.addingTimeInterval(-3600))]) })
        let o = OtherMacs(memory: AlertMemory(load: { (records, said) }, defaults: nil), records: { _ in records }, client: client, keys: keys, defaults: nil, read: { $0.contains("Google Chrome") ? chrome : nil }, os: 26)
        func settle() async throws { for _ in 0..<200 { try await Task.sleep(for: .milliseconds(50)); if !o.working { return } } }

        o.turnOn(); try await settle()
        print("LIVE state", o.state, "facts", o.saved.sent?.facts.count ?? 0, "apps", o.saved.news?.apps.count ?? 0, "macs", o.saved.news?.macs as Any, "common", o.saved.news?.common.count ?? -1)
        #expect(o.state == .on && o.saved.sent?.facts.count == 3 + kinds.count)
        // The two app lists are the same, so what Pulse shows before is what it sends after.
        #expect(o.saved.news?.apps == PublicApps.bundled.apps)
        let key = try #require(keys.key); print("LIVE joined"); let facts = o.saved.sent?.facts ?? []
        await #expect(throws: ShareError.refused(409, "already_reported")) { try await client.report(.init(os: 26, week: ShareCount.week(now), facts: facts), key: key) }

        o.turnOff(); try await settle()
        #expect(keys.key == nil && !o.saved.leaving); if case .deleted = o.state {} else { Issue.record("\(o.state)") }
        await #expect(throws: ShareError.refused(401, "unknown_key")) { try await client.leave(key: key) }
    }
}

/// Keeps a made-up key in the login keychain for a moment: PULSE_KEYCHAIN=1 swift test --skip-build --filter ShareKeychainCheck
@Suite(.enabled(if: ProcessInfo.processInfo.environment["PULSE_KEYCHAIN"] != nil)) struct ShareKeychainCheck {
    @Test func keepsReplacesAndForgets() throws {
        let k = ShareKeychain(service: "Mojo Pulse test \(UUID().uuidString)")
        defer { try? k.delete() }
        #expect(try k.read() == nil)
        try k.write("made-up-1"); #expect(try k.read() == "made-up-1")
        try k.write("made-up-2"); #expect(try k.read() == "made-up-2")
        try k.delete(); #expect(try k.read() == nil)
        try k.delete()   // nothing there is fine
    }
}
