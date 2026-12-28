import Foundation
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

@Suite("Fake AI apps") struct FakeAITests {
    private func info(_ label: TrustLabel, _ team: String? = nil) -> TrustInfo { TrustInfo(label: label, teamID: team, hardenedRuntime: false, notarized: false) }
    private func fake(_ name: String, _ label: TrustLabel, _ team: String? = nil, path: String? = nil) -> String? { TrustEvaluator.impersonatedBrand(name: name, info: info(label, team), path: path) }
    private let stranger = TrustLabel.developerID("Someone (AAAAAAAAAA)")

    @Test("The real ones pass", arguments: [("Claude", "Q6L2SF6YDW"), ("Claude Code", "Q6L2SF6YDW"), ("ChatGPT", "2DC432GLL2"), ("ChatGPT Classic", "2DC432GLL2"), ("Codex", "2DC432GLL2"), ("Grok", "5Y6N3AJ54S"), ("Grok Build", "VDXQ22DGB9"), ("Grok Build", "5Y6N3AJ54S"), ("Cursor", "VDXQ22DGB9"), ("Ollama", "3MU9H2V9Y9"), ("LM Studio", "D65G88RHWN"), ("Antigravity", "EQHXZ8M8AV")])
    func real(name: String, team: String) { #expect(fake(name, .developerID("X (\(team))"), team) == nil) }

    @Test("Copies are caught", arguments: ["Claude", "Claude Code", "ChatGPT", "Grok", "Grok Build", "Ollama", "LM Studio"])
    func copies(name: String) {
        #expect(fake(name, .adhoc) == name); #expect(fake(name, .unsigned) == name)
        #expect(fake(name, stranger, "AAAAAAAAAA") == name)              // a signed copy
        #expect(fake(name + "\u{200B}", .adhoc) == name)                 // a hidden character in the name
        #expect(fake(name + " Installer", .unsigned) == name)
    }

    @Test func smallToolsWithTheirNamesAreNotFakes() {
        for n in ["Claude Usage", "ChatGPT Menu", "Ollama Bar", "Claudette", "Grokking", "Claude Code URL Handler"] { #expect(fake(n, .adhoc) == nil, "\(n)"); #expect(fake(n, stranger, "AAAAAAAAAA") == nil, "\(n)") }
        #expect(fake("Claude Desktop", stranger, "AAAAAAAAAA") == nil); #expect(fake("Claude Desktop", .adhoc) == "Claude")
        #expect(fake("ollama", .adhoc) == nil)                            // the command, built by Homebrew
    }

    @Test func ordinaryWordsNeedMoreProof() {
        for n in ["Cursor", "Codex", "Windsurf", "Kiro", "Antigravity"] { #expect(fake(n, stranger, "AAAAAAAAAA") == nil); #expect(fake(n, .unsigned) == n) }
    }

    @Test func theAppStoreAndAMissingFileAreNoProof() {
        #expect(fake("ChatGPT", .macAppStore, "AAAAAAAAAA") == nil)
        #expect(fake("Claude", .unknown, path: "/Applications/not-here-\(UUID()).app") == nil)   // replaced by its update
        #expect(fake("Claude", .unknown, path: "/Applications") == "Claude")
    }

    @Test func websitesKeptAsAppsAreNotFakes() throws {
        let fm = FileManager.default, home = fm.temporaryDirectory.appendingPathComponent("web-\(UUID())"); defer { try? fm.removeItem(at: home) }
        func app(_ folder: String, _ id: String) throws -> String {
            let a = home.appendingPathComponent(folder + "/ChatGPT.app/Contents"); try fm.createDirectory(at: a, withIntermediateDirectories: true)
            #expect(NSDictionary(dictionary: ["CFBundleIdentifier": id]).write(to: a.appendingPathComponent("Info.plist"), atomically: true))
            return a.deletingLastPathComponent().path
        }
        let chrome = try app("Applications/Chrome Apps.localized", "com.google.Chrome.app.abc"), safari = try app("Applications", "com.apple.Safari.WebApp.ABC")
        #expect(TrustEvaluator.isWebApp(chrome, home: home.path)); #expect(TrustEvaluator.isWebApp(chrome + "/Contents/MacOS/app_mode_loader", home: home.path)); #expect(TrustEvaluator.isWebApp(safari, home: home.path))
        #expect(!TrustEvaluator.isWebApp(try app("Downloads", "com.google.Chrome.app.abc"), home: home.path))
        for (n, id) in ["com.google.Chrome.canary.app.abc", "com.microsoft.edgemac.Dev.app.abc", "com.brave.Browser.nightly.app.abc", "com.apple.Safari.WebApp.1234"].enumerated() { #expect(TrustEvaluator.isWebApp(try app("Applications/yes\(n)", id), home: home.path)) }
        for (n, id) in ["com.google.Chrome.fake.app.abc", "com.google.Chrome.app", "com.google.Chromes.app.abc", "com.google.Chrome.beta"].enumerated() { #expect(!TrustEvaluator.isWebApp(try app("Applications/no\(n)", id), home: home.path)) }
        #expect(!TrustEvaluator.isWebApp(try app("Applications/Other", "com.someone.chatgpt"), home: home.path))
        let mark = "0083;0;Safari;"; #expect(setxattr(chrome, "com.apple.quarantine", mark, mark.utf8.count, 0, 0) == 0)
        #expect(!TrustEvaluator.isWebApp(chrome, home: home.path))        // it was downloaded
    }

    @Test func theAlertNamesTheMaker() {
        #expect(AlertWords.maker(of: "Claude") == "Anthropic"); #expect(AlertWords.maker(of: "ChatGPT") == "OpenAI"); #expect(AlertWords.maker(of: "Grok Build") == "its own developer")
        #expect(Set(TrustEvaluator.aiApps.map(\.brand)).count == TrustEvaluator.aiApps.count)
    }

    /// `PULSE_APPS=1`: every app on this Mac, so a wrong accusation shows before a release.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PULSE_APPS"] != nil)) func appsOnThisMac() {
        let fm = FileManager.default, home = NSHomeDirectory(); var n = 0
        for folder in ["/Applications", "/Applications/Utilities", home + "/Applications", home + "/Applications/Chrome Apps.localized"] {
            for a in (try? fm.contentsOfDirectory(atPath: folder)) ?? [] where a.hasSuffix(".app") {
                let path = folder + "/" + a, exe = Bundle(path: path)?.executablePath ?? path; n += 1
                for name in Set([String(a.dropLast(4)), Bundle(path: path)?.infoDictionary?["CFBundleName"] as? String ?? ""]) {
                    let b = TrustEvaluator.impersonatedBrand(name: name, info: ProcessTrust.evaluate(path: exe), path: exe)
                    #expect(b == nil, "\(name) would be called a fake \(b ?? "")")
                }
            }
        }
        print("apps checked:", n)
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
