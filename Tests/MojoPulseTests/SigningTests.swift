import Testing
@testable import MojoPulse

/// `codesign -dv --verbose=2` reports, trimmed to the lines the classifier reads.
private func report(authorities: [String], team: String = "not set", flags: String = "0x0(none)",
                    extra: String = "") -> String {
    var lines = ["Executable=/x/Example", "Identifier=com.example.app",
                 "CodeDirectory v=20400 size=649 flags=\(flags) hashes=9+8 location=embedded"]
    lines += authorities.map { "Authority=\($0)" }
    lines.append("TeamIdentifier=\(team)")
    if !extra.isEmpty { lines.append(extra) }
    return lines.joined(separator: "\n")
}

private let appleChain = ["Apple Code Signing Certification Authority", "Apple Root CA"]
private let storeChain = ["Apple Worldwide Developer Relations Certification Authority", "Apple Root CA"]
private let devIDChain = ["Developer ID Certification Authority", "Apple Root CA"]

@Suite struct SigningClassificationTests {
    @Test("Both of Apple's own leaf names are Apple", arguments: ["Software Signing", "macOS Software Signing"])
    func appleLeaves(leaf: String) {
        let info = ProcessTrust.classify(codesignReport: report(authorities: [leaf] + appleChain))
        #expect(info.label == .apple)
        #expect(!info.label.isElevated)
    }

    @Test("A self-signed certificate borrowing Apple's leaf name is not Apple",
          arguments: ["Software Signing", "macOS Software Signing", "Apple Mac OS Application Signing"])
    func forgedLeafName(leaf: String) {
        #expect(ProcessTrust.classify(codesignReport: report(authorities: [leaf])).label == .unknown)
    }

    @Test func appStoreIsTheTeamNotApple() {
        let info = ProcessTrust.classify(codesignReport: report(
            authorities: ["Apple Mac OS Application Signing"] + storeChain, team: "TEAM123456"))
        #expect(info.label == .macAppStore)
        #expect(info.teamID == "TEAM123456")
    }

    @Test func developerID() {
        let info = ProcessTrust.classify(codesignReport: report(
            authorities: ["Developer ID Application: Example, Inc. (TEAM123456)"] + devIDChain,
            team: "TEAM123456", flags: "0x10000(runtime)", extra: "Notarization Ticket=stapled"))
        #expect(info.label == .developerID("Example, Inc. (TEAM123456)"))
        #expect(info.hardenedRuntime)
        #expect(info.notarized)
    }

    @Test func adhocUnsignedAndUnreadable() {
        #expect(ProcessTrust.classify(codesignReport: report(authorities: [], flags: "0x20002(adhoc,linker-signed)")).label == .adhoc)
        #expect(ProcessTrust.classify(codesignReport: "/x/tool: code object is not signed at all").label == .unsigned)
        #expect(ProcessTrust.classify(codesignReport: "").label == .unknown)
        #expect(ProcessTrust.classify(codesignReport: "/x: No such file or directory").label == .unknown)
    }

    @Test("The real system Mail and Finder classify as Apple on this macOS")
    func liveSystemApps() {
        for path in ["/System/Applications/Mail.app", "/System/Library/CoreServices/Finder.app"] {
            let info = ProcessTrust.evaluate(path: path)
            #expect(info.label == .apple, "\(path)")
            #expect(TrustEvaluator.impersonatedBrand(name: "Mail", info: info) == nil)
        }
    }

    @Test("Process detail names the same signer as the classifier")
    func detailSummary() {
        #expect(ProcessDetailFetcher.signerSummary(
            codesignReport: report(authorities: ["macOS Software Signing"] + appleChain)) == "Apple")
        #expect(ProcessDetailFetcher.signerSummary(
            codesignReport: report(authorities: ["Some Local Cert"])) == "Some Local Cert")
    }
}

@Suite struct ImpersonationTests {
    private func info(_ label: TrustLabel, team: String? = nil) -> TrustInfo {
        TrustInfo(label: label, teamID: team, hardenedRuntime: false, notarized: false)
    }

    @Test func applesOwnMailIsNotAnImpostor() {
        let real = ProcessTrust.classify(codesignReport: report(authorities: ["macOS Software Signing"] + appleChain))
        #expect(TrustEvaluator.impersonatedBrand(name: "Mail", info: real) == nil)
    }

    @Test("Fakes still alert", arguments: [TrustLabel.adhoc, .unsigned, .unknown, .developerID("Someone (AAAAAAAAAA)")])
    func fakeMail(label: TrustLabel) {
        #expect(TrustEvaluator.impersonatedBrand(name: "Mail", info: info(label)) == "Mail")
    }

    @Test func thirdPartyBrandNeedsItsOwnTeam() {
        #expect(TrustEvaluator.impersonatedBrand(name: "Slack", info: info(.developerID("Slack"), team: "BQR82RBBHL")) == nil)
        #expect(TrustEvaluator.impersonatedBrand(name: "Slack", info: info(.developerID("X"), team: "AAAAAAAAAA")) == "Slack")
        #expect(TrustEvaluator.impersonatedBrand(name: "Zoom\u{200B}", info: info(.adhoc)) == "Zoom")
    }
}

@Suite struct AppStoreSellerTests {
    @Test func onlyAnAppStoreSignatureEarnsALookup() {
        #expect(AppStoreLookup.sellerLookupID(label: .macAppStore, bundleID: "com.example.app") == "com.example.app")
        for label in [TrustLabel.adhoc, .unsigned, .unknown, .apple, .developerID("X (AAAAAAAAAA)")] {
            #expect(AppStoreLookup.sellerLookupID(label: label, bundleID: "com.example.app") == nil)
        }
        #expect(AppStoreLookup.sellerLookupID(label: .macAppStore, bundleID: nil) == nil)
    }
}
