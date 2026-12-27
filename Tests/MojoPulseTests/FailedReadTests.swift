import Combine
import Foundation
import Testing
@testable import MojoPulse

private func scan(
    firewall: PostureState = .ok,
    listeners: (exposed: [ExposedService], unexpected: [ListenerItem])? = ([], []),
    trust: TrustScanResult? = TrustScanResult(),
    persistence: [String: [PersistenceItem]] = ["User LaunchAgents": [], "LaunchAgents": [], "LaunchDaemons": []],
    xprotect: XProtectStatus? = nil
) -> RawSecurityScan {
    RawSecurityScan(fileVault: .ok, sip: .ok, gatekeeper: .ok, firewall: firewall, autoLogin: .ok,
                    guestAccount: .ok, listeners: listeners, trust: trust, persistence: persistence,
                    xprotect: xprotect)
}

private func item(_ name: String, in location: String = "LaunchAgents") -> PersistenceItem {
    PersistenceItem(key: "\(location)|\(name).plist", label: name, path: "/opt/\(name)", location: location)
}

private let ssh = ExposedService(name: "Remote Login (SSH)", port: 22)

@Suite struct FailedScanTests {
    @Test("What a scan couldn't read is carried over, not reported as clear")
    func fillsGaps() {
        let tool = suspect("tool", path: "/private/tmp/tool")
        let before = scan(firewall: .problem, listeners: ([ssh], []), trust: TrustScanResult(suspect: [tool]),
                          persistence: ["LaunchAgents": [item("a")], "LaunchDaemons": []])
        let failed = scan(firewall: .unknown, listeners: nil, trust: nil, persistence: ["LaunchDaemons": []])
        let filled = failed.filling(from: before)
        #expect(filled.firewall == .problem)
        #expect(filled.listeners?.exposed == [ssh])
        #expect(filled.trust?.suspect.map(\.name) == ["tool"])
        #expect(filled.persistence["LaunchAgents"] == [item("a")])
        #expect(!failed.isComplete)
    }

    @Test func aRealAllClearReplacesWhatWasThere() {
        let before = scan(firewall: .problem, listeners: ([ssh], []),
                          trust: TrustScanResult(suspect: [suspect("tool", path: "/private/tmp/tool")]))
        let filled = scan().filling(from: before)
        #expect(filled.firewall == .ok)
        #expect(filled.listeners?.exposed.isEmpty == true)
        #expect(filled.trust?.suspect.isEmpty == true)
    }

    @Test func aMissingFolderIsEmptyAndAnUnreadableOneIsMissing() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pulse-startup-\(UUID().uuidString)")
        let locked = dir.appendingPathComponent("locked")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path)
            try? FileManager.default.removeItem(at: dir)
        }
        let found = SecurityScanner.persistenceItems(in: [("gone", dir.appendingPathComponent("gone")), ("locked", locked)])
        #expect(found["gone"]?.isEmpty == true)
        #expect(found["locked"] == nil)
    }

    @Test("A tool that had to be stopped gives no answer rather than half of one")
    func stoppedTool() {
        #expect(Shell.complete("/bin/sh", ["-c", "echo partial; exec sleep 5"], timeout: 0.3) == nil)
        #expect(Shell.complete("/bin/sh", ["-c", "exit 1"]) == "")
        #expect(Shell.complete("/bin/sh", ["-c", "exit 1"], successOnly: true) == nil)
    }
}

/// The collector around those scans, with its baselines in throwaway defaults.
@MainActor
@Suite struct SecurityCollectorTests {
    /// A path rather than a name, so nothing lands in ~/Library/Preferences.
    private let file = FileManager.default.temporaryDirectory.appendingPathComponent("pulse-tests-\(UUID().uuidString)")
    private let baseline: SecurityBaselineStore
    private let trust: TrustBaselineStore
    private let settings: Settings
    private let collector: SecurityCollector

    init() throws {
        let defaults = try #require(UserDefaults(suiteName: file.path))
        baseline = SecurityBaselineStore(defaults: defaults)
        trust = TrustBaselineStore(defaults: defaults)
        settings = Settings(defaults: defaults)
        settings.securityMonitoringEnabled = true
        collector = SecurityCollector(settings: settings, baseline: baseline, trustBaseline: trust)
    }

    private func apply(_ raw: RawSecurityScan) {
        collector.apply(raw, baselineKeys: baseline.knownKeys(), baselineSeeded: baseline.isSeeded)
    }

    private func cleanUp() {
        UserDefaults().removePersistentDomain(forName: file.path)
        try? FileManager.default.removeItem(at: file.appendingPathExtension("plist"))
    }

    @Test("The first reading is adopted only once everything could be read")
    func seeding() {
        defer { cleanUp() }
        apply(scan(trust: nil, persistence: ["LaunchAgents": []]))
        #expect(!baseline.isSeeded)
        #expect(!trust.isSeeded)
        #expect(collector.lastScanAt == nil)

        apply(scan(persistence: ["User LaunchAgents": [], "LaunchAgents": [item("old")], "LaunchDaemons": []]))
        #expect(baseline.isSeeded)
        #expect(trust.isSeeded)
        #expect(collector.lastScanAt != nil)
        #expect(collector.current.newPersistenceItems.isEmpty)

        apply(scan(persistence: ["User LaunchAgents": [], "LaunchAgents": [item("old"), item("new")], "LaunchDaemons": []]))
        #expect(collector.current.newPersistenceItems.map(\.label) == ["new"])
    }

    @Test func aFailedScanKeepsFindingsAndTheLastCheckedTime() {
        defer { cleanUp() }
        apply(scan(firewall: .problem, listeners: ([ssh], [])))
        let checked = collector.lastScanAt
        apply(scan(firewall: .unknown, listeners: nil, trust: nil, persistence: [:]))
        #expect(collector.current.firewall == .problem)
        #expect(collector.current.exposedServices == [ssh])
        #expect(collector.lastScanAt == checked)
    }

    private func switches(firewall: PostureState, _ at: Date = Date()) -> SwitchRead {
        SwitchRead(fileVault: .ok, sip: .ok, gatekeeper: .ok, firewall: firewall, autoLogin: .ok, guestAccount: .ok, listeners: ([], []), at: at)
    }

    @Test("Turning the firewall on clears the warning without waiting for a scan")
    func switchedOnInBetween() {
        defer { cleanUp() }
        collector.apply(switches(firewall: .ok)); #expect(collector.current == .empty)   // nothing to compare with yet
        apply(scan(firewall: .problem, listeners: ([ssh], []), persistence: ["User LaunchAgents": [], "LaunchAgents": [item("a")], "LaunchDaemons": []]))
        var told = 0; collector.onChange = { told += 1 }
        collector.apply(switches(firewall: .ok))
        #expect(collector.current.firewall == .ok && collector.current.exposedServices.isEmpty && told == 1)
        collector.apply(switches(firewall: .unknown)); #expect(collector.current.firewall == .ok && told == 1)
    }

    @Test("A scan that began before the switch was flipped does not bring the warning back")
    func aSlowScanKnowsLess() {
        defer { cleanUp() }
        let began = Date()
        apply(scan(firewall: .problem))
        collector.apply(switches(firewall: .ok, began + 1))
        collector.apply(scan(firewall: .problem), baselineKeys: [], baselineSeeded: true, began: began)
        #expect(collector.current.firewall == .ok)
        collector.apply(scan(firewall: .problem), baselineKeys: [], baselineSeeded: true, began: began + 2)
        #expect(collector.current.firewall == .problem, "turned off again since")
    }

    @Test("A look at the switches is quick enough to repeat")
    func quickLook() {
        let from = Date(), read = SecurityScanner.switches(), took = Date().timeIntervalSince(from)
        print("LIVE switches \(Int(took * 1000)) ms, firewall \(read.firewall)")
        #expect(read.firewall != .unknown && took < 3)
    }

    @Test("A scan that lands after monitoring was switched off is dropped")
    func switchedOff() {
        defer { cleanUp() }
        settings.securityMonitoringEnabled = false
        apply(scan(firewall: .problem))
        #expect(collector.current == .empty)
    }

    @Test func anUnreadableLogKeepsTheLastMalwareStatus() {
        defer { cleanUp() }
        var good = XProtectStatus.unknown
        good.available = true
        good.lastScan = t0
        apply(scan(xprotect: good))
        apply(scan(xprotect: .unknown))
        #expect(collector.current.xprotect == good)
    }
}

@Suite struct XProtectLogTests {
    private func line(_ time: String, _ category: String, _ message: String) -> String {
        let object: [String: Any] = ["timestamp": "2026-12-01 \(time).000000+0000", "category": category,
                                     "eventMessage": message, "processImagePath": "/x/XProtectRemediatorPirrit"]
        return String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    @Test("A scan that only started isn't a scan, and a finished one doesn't say what it found")
    func plainText() throws {
        let started = SecurityScanner.parseXProtectLog(line("10:00:00", "Runner", "Starting system scan"))
        #expect(started.lastScan == nil)
        let both = SecurityScanner.parseXProtectLog([
            line("10:00:00", "Runner", "Finished system scan"), line("11:00:00", "Runner", "Starting system scan"),
        ].joined(separator: "\n"))
        #expect(both.lastScan == ISO8601DateFormatter().date(from: "2026-12-01T10:00:00Z"))
        #expect(!both.reportsResults)
        var status = XProtectStatus.unknown
        status.lastScan = both.lastScan
        #expect(!status.foundNothing)
    }

    @Test func structuredEventsCarryResults() {
        let clean = line("10:00:00", "XPEvent.structured", #"{"caused_by":[],"status_message":"NoThreatDetected"}"#)
        let threat = line("11:00:00", "XPEvent.structured", #"{"caused_by":["x"],"status_message":"Removed"}"#)
        let quiet = SecurityScanner.parseXProtectLog(clean)
        #expect(quiet.reportsResults)
        #expect(quiet.detections.isEmpty)
        let found = SecurityScanner.parseXProtectLog(clean + "\n" + threat)
        #expect(found.detections.map(\.status) == ["Removed"])
    }

    @Test func anEmptyLogSaysNothing() {
        let log = SecurityScanner.parseXProtectLog(#"{"count":0,"finished":1}"#)
        #expect(log.lastScan == nil)
        #expect(!log.reportsResults)
    }
}

@MainActor
@Suite struct PublicAddressTests {
    /// Answers with whatever the test sets; nothing leaves the Mac.
    private final class Answers: @unchecked Sendable { var ip: String? = "198.51.100.7" }

    @Test func forgottenWhenTheConnectionGoes() async {
        let answers = Answers()
        let info = NetworkInfo(fetchIP: { _ in answers.ip }, lookUp: { GeoInfo(ip: $0, data: ["city": "Springfield"]) })
        await info.refreshPublic()
        #expect(info.publicIP == "198.51.100.7")
        #expect(info.egress?.city == "Springfield")
        info.wentOffline()
        #expect(info.publicIP == nil)
        #expect(info.egress == nil)
        await info.refreshPublic()
        #expect(info.publicIP == "198.51.100.7")
    }

    @Test("After the connection changed, an unreadable address isn't assumed to be the old one")
    func changedConnection() async {
        let answers = Answers()
        let info = NetworkInfo(fetchIP: { _ in answers.ip }, lookUp: { _ in nil })
        await info.refreshPublic()
        answers.ip = nil
        await info.refreshPublic(force: true)
        #expect(info.publicIP == nil)
    }
}
