import Foundation
import Testing
@testable import MojoPulse

private func facts(_ label: TrustLabel, notarized: Bool = false, accepted: Bool? = false, note: String = "", intact: Bool? = true, name: String = "Notely.app",
                   kind: AppCheckTarget.Kind = .app, seller: AppStoreLookup.Outcome? = nil, access: [String] = [], sandboxed: Bool? = false) -> AppCheckFacts {
    let t = AppCheckTarget(url: URL(fileURLWithPath: "/tmp/\(name)"), kind: kind, displayName: name, executableURL: nil, bundleID: nil, version: nil, flatSizeBytes: nil)
    let s = AppCheckSigning(trust: TrustInfo(label: label, teamID: nil, hardenedRuntime: true, notarized: notarized), chain: [], signedOn: nil, identifier: nil)
    var f = AppCheckFacts(target: t, signing: s, integrity: AppCheckIntegrity(intact: intact, detail: ""), gatekeeper: AppCheckGatekeeper(accepted: accepted, sourceNote: note))
    f.caps = AppCheckCapabilities(entries: access.map { AppCheckPrivacyEntry(name: $0, reason: nil, sensitive: true) }, sandboxed: sandboxed, networkClient: false, networkServer: false)
    f.inside = AppCheckInside(architectures: [], techStack: nil, frameworks: [], xpcServices: 0, appExtensions: 0, loginItems: 0, privilegedHelpers: 0, bundleSizeBytes: nil)
    f.verdict = AppCheckEngine.verdict(target: t, signing: s, integrity: f.integrity!, gatekeeper: f.gatekeeper!, quarantine: nil, caps: f.caps!, inside: f.inside!, running: nil)
    f.seller = seller
    return f
}
private func value(_ rows: [AppCheckSummary.Row], _ label: String) -> String? { rows.first { $0.label == label }?.value }

@Suite struct AppCheckPageTests {
    @Test("\"Unnotarized\" is not \"notarized\"")
    func unnotarized() {
        #expect(!AppCheckGatekeeper(accepted: false, sourceNote: "Unnotarized Developer ID").saysNotarized)
        #expect(AppCheckGatekeeper(accepted: true, sourceNote: "Notarized Developer ID").saysNotarized)
        let f = facts(.developerID("Example Software (ABCDE12345)"), note: "Unnotarized Developer ID")
        #expect(f.verdict?.tier == .caution)
        #expect(value(AppCheckSummary.maker(f), "Checked by Apple") == "No")
        #expect(f.verdict?.chips.contains { $0.label == "Not notarized" } == true)
    }

    @Test("Signed but not checked by Apple reads as the design says")
    func board() {
        let f = facts(.developerID("Example Software (ABCDE12345)"), note: "Unnotarized Developer ID", access: ["Camera", "Microphone", "Automation (controls other apps)"])
        let b = AppCheckSummary.banner(f), who = AppCheckSummary.maker(f), can = AppCheckSummary.access(f)
        #expect(b.tone == .watch && b.title == "Be careful with this app")
        #expect(b.text == "Apple has not checked it. Open it only if you know who sent it to you.")
        #expect(who.map(\.label) == ["Signed by its maker", "Changed since it was signed", "Checked by Apple", "On the App Store"])
        #expect(who[0].value == "Yes, Example Software" && who[1].value == "No" && who[0].mark == .good && who[2].mark == .bad)
        #expect(can.prefix(3).allSatisfy { $0.value == "May ask" })
    }

    @Test("A notarized, unchanged app is fine; one that could not be read is not")
    func good() {
        let ok = facts(.developerID("311 Labs, LLC. (ABCDE12345)"), notarized: true, accepted: true, note: "Notarized Developer ID")
        #expect(AppCheckSummary.banner(ok).tone == .ok)
        #expect(value(AppCheckSummary.maker(ok), "Signed by its maker") == "Yes, 311 Labs, LLC.")
        let blind = facts(.developerID("A (ABCDE12345)"), notarized: true, accepted: true, note: "Notarized Developer ID", intact: nil)
        #expect(AppCheckSummary.banner(blind).tone != .ok)
        #expect(value(AppCheckSummary.maker(blind), "Changed since it was signed") == "Not known")
        let silent = facts(.developerID("A (ABCDE12345)"), accepted: nil, note: "Assessment unavailable.")
        #expect(AppCheckSummary.banner(silent).tone == .watch)
        #expect(value(AppCheckSummary.maker(silent), "Checked by Apple") == "Not known")
    }

    @Test("Changed, unsigned and fake apps are serious")
    func bad() {
        #expect(AppCheckSummary.banner(facts(.developerID("A (ABCDE12345)"), notarized: true, accepted: false, intact: false)).title == "Do not open this app")
        let fake = facts(.unsigned, intact: nil, name: "Google Chrome.app")
        #expect(AppCheckSummary.banner(fake).tone == .serious)
        #expect(AppCheckSummary.banner(fake).title == "This is not the real Google Chrome")
        #expect(value(AppCheckSummary.maker(fake), "Signed by its maker") == "No")
    }

    @Test("Nothing is claimed while the check runs")
    func running() {
        let f = AppCheckFacts(target: facts(.apple).target)
        #expect(AppCheckSummary.banner(f).tone == .neutral)
        #expect(AppCheckSummary.maker(f).allSatisfy { $0.mark == .waiting })
        #expect(AppCheckSummary.access(f).allSatisfy { $0.value == "Checking" })
    }

    @Test("App Store row says what Apple said")
    func store() {
        #expect(value(AppCheckSummary.maker(facts(.macAppStore, accepted: true, seller: .found(name: "Notely", seller: "Example"))), "On the App Store") == "Yes, sold by Example")
        #expect(value(AppCheckSummary.maker(facts(.macAppStore, accepted: true, seller: .notFound)), "On the App Store") == "Not listed")
        #expect(value(AppCheckSummary.maker(facts(.macAppStore, accepted: true, seller: .failed)), "On the App Store") == "Apple did not answer")
        #expect(value(AppCheckSummary.maker(facts(.unsigned)), "On the App Store") == "Not checked")
    }

    @Test("Only apps say what they can ask for")
    func access() {
        #expect(AppCheckSummary.access(facts(.adhoc, kind: .script)).allSatisfy { $0.value == "Not known" })
        let boxed = AppCheckSummary.access(facts(.adhoc, access: ["Camera"], sandboxed: true))
        #expect(boxed[0].value == "May ask for the camera" && boxed[1].value == "Only files you pick")
    }
}
