import Foundation
import Testing
@testable import MojoPulse

@Suite("Processes page")
struct ProcessesPageTests {
    private func trust(_ label: TrustLabel, notarized: Bool = false) -> TrustInfo { TrustInfo(label: label, teamID: nil, hardenedRuntime: true, notarized: notarized) }
    private func proc(_ pid: Int, _ ppid: Int, _ name: String, cpu: Double = 0, depth: Int = 1, role: HelperRole? = nil, path: String = "/x") -> FamilyProc {
        FamilyProc(pid: pid, ppid: ppid, name: name, path: path, cpu: cpu, memBytes: UInt64(pid), depth: depth, role: role)
    }
    private func host(_ key: String, org: String? = nil, country: String? = nil, risk: GeoInfo.Risk = .normal, tags: [String] = [], remotes: [String], pid: Int = 1, unchecked: Int = 0) -> HostGroup {
        HostGroup(key: key, displayHost: key, org: org, countryCode: country, tags: tags, risk: risk,
                  endpoints: remotes.enumerated().map { .init(pid: pid, proto: "tcp", local: "10.0.0.2:\($0)", remote: $1, state: "ESTABLISHED", rttMs: nil, inRate: 1000, outRate: 24) },
                  inRate: 1000, outRate: 24, listening: false, unchecked: unchecked)
    }

    @Test func madeByTellsUnknownFromNone() {
        #expect(ProcessText.madeBy(nil).text == "Checking")
        #expect(ProcessText.madeBy(trust(.unknown)).text == "Unknown")
        #expect(ProcessText.madeBy(trust(.adhoc)).text == "No known developer")
        #expect(ProcessText.madeBy(trust(.developerID("311 Labs, LLC. (7UURCYAQ8Y)"))).text == "311 Labs, LLC.")
        #expect(ProcessText.madeBy(trust(.apple)).known)
    }

    @Test func countsReadNaturally() {
        #expect(ProcessText.count(apps: 27, processes: 1027) == "27 apps, \(1027.formatted()) processes")
        #expect(ProcessText.count(apps: 1, processes: 1) == "1 app, 1 process")
    }

    @Test func emptyListNeverClaimsMoreThanWasChecked() {
        #expect(ProcessText.empty(query: "", tab: .unverified, allChecked: false, total: 9).title == "Still checking")
        #expect(ProcessText.empty(query: "", tab: .unverified, allChecked: true, total: 9).title == "Everything has a known developer")
        #expect(ProcessText.empty(query: "node", tab: .apps, allChecked: true, total: 9).title.contains("node"))
    }

    @Test func busiestPutsTheAppFirstAndFoldsTheRest() {
        let family = [proc(1, 0, "App", cpu: 1, depth: 0)] + (2...9).map { proc($0, 1, "h\($0)", cpu: Double($0)) }
        let b = InspectorText.busiest(family, target: 1)
        #expect(b.top.map(\.pid) == [1, 9, 8, 7]); #expect(b.rest.count == 5)
        // Four helpers all fit, rather than "1 more".
        let small = InspectorText.busiest(Array(family.prefix(5)), target: 1)
        #expect(small.top.count == 5); #expect(small.rest.isEmpty)
    }

    @Test func branchStopsAtTheNextSibling() {
        let all = [proc(1, 0, "a", depth: 0), proc(2, 1, "b"), proc(3, 2, "c", depth: 2), proc(4, 1, "d")]
        #expect(InspectorText.branch(of: 2, in: all).map(\.pid) == [2, 3])
        #expect(InspectorText.branch(of: 99, in: all).isEmpty)
    }

    @Test func helperNamesLoseTheirBracketsOnlyWhenTheRoleIsKnown() {
        #expect(InspectorText.name(proc(2, 1, "Google Chrome Helper (Renderer)", role: .renderer)) == "Google Chrome Helper")
        #expect(InspectorText.name(proc(2, 1, "tool (old)")) == "tool (old)")
    }

    @Test func jobsArePlainWords() {
        let root = proc(1, 0, "Claude", depth: 0, path: "/Applications/Claude.app/Contents/MacOS/Claude")
        let own = proc(2, 1, "helper", path: "/Applications/Claude.app/Contents/Helpers/helper"), shell = proc(3, 1, "zsh", path: "/bin/zsh")
        let f = FamilySnapshot(rootPID: 1, procs: [root, own, shell], cpuTotal: 0, memTotal: 0)
        #expect(InspectorText.job(root, in: f, browser: false) == "Main app")
        #expect(InspectorText.job(own, in: f, browser: false) == "Helper")
        #expect(InspectorText.job(shell, in: f, browser: false) == "Started by Claude")
        #expect(InspectorText.job(proc(4, 1, "r", role: .renderer), in: f, browser: true) == "Page")
    }

    @Test func nothingFlaggedNeedsEveryAddressLookedUp() {
        let known = host("a.com", org: "A", country: "US", remotes: ["1.1.1.1:443", "1.1.1.2:443"])
        #expect(InspectorText.connectionNote(InspectorText.companies([known])) == "2 open, nothing flagged")
        let unknown = host("b.com", remotes: ["8.8.8.8:443"], unchecked: 1)
        #expect(InspectorText.connectionNote(InspectorText.companies([known, unknown])) == "3 open, 1 not looked up")
        let bad = host("c.com", org: "C", risk: .alert, tags: ["known attacker"], remotes: ["9.9.9.9:443"])
        let all = InspectorText.companies([known, unknown, bad])
        #expect(InspectorText.connectionNote(all) == "4 open, 1 flagged, 1 not looked up")
        #expect(all.first?.name == "C"); #expect(all.first?.place.contains("known attacker") == true)
        #expect(InspectorText.connectionNote([]) == "")
    }

    @Test func companiesFoldHostsAndNameTheLocalNetwork() {
        let c = InspectorText.companies([host("a.com", org: "A", country: "US", remotes: ["1.1.1.1:1"]), host("b.com", org: "A", country: "IE", remotes: ["1.1.1.2:1"]), host("192.168.1.4", remotes: ["192.168.1.4:80"])])
        #expect(c.count == 2); #expect(c.first?.count == 2)
        #expect(c.last?.name == "Your own network"); #expect(c.last?.unchecked == 0)
    }

    @Test func onlyKeepsTheConnectionsOfTheseProcesses() {
        let g = [host("a.com", remotes: ["1.1.1.1:1"], pid: 5), host("b.com", remotes: ["1.1.1.2:1"], pid: 6)]
        #expect(InspectorText.only([6], in: g).map(\.key) == ["b.com"])
    }

    @Test func addressesLoseTheirPort() {
        #expect(ProcessInspectorModel.address("1.2.3.4:443") == "1.2.3.4")
        #expect(ProcessInspectorModel.address("[2606:4700::1]:443") == "2606:4700::1")
    }

    @Test func approvalIsOnlyClaimedWhenSeen() {
        #expect(InspectorText.signer(trust(.developerID("Google LLC (EQ)"), notarized: true)) == "Google LLC, signed and approved by Apple")
        #expect(InspectorText.signer(trust(.developerID("Google LLC (EQ)"))) == "Google LLC, signed")
        #expect(InspectorText.approved(trust(.developerID("x"))).hasPrefix("Not confirmed"))
        #expect(InspectorText.approved(trust(.unknown)) == "Unknown")
    }

    @Test func memoryTrendIgnoresSmallMoves() {
        let t = Date(), mb = 1_048_576.0
        func s(_ v: [Double]) -> [MetricSample] { v.enumerated().map { MetricSample(timestamp: t.addingTimeInterval(Double($0) * 10), value: $1 * mb) } }
        #expect(InspectorText.memoryTrend(s([100])) == "watching for changes")
        #expect(InspectorText.memoryTrend(s([5000, 5010, 5040])) == "steady")
        #expect(InspectorText.memoryTrend(s([100, 150, 200])) == "up 100 MB in the last minute")
        #expect(InspectorText.memoryTrend(s([200, 150, 100])) == "down 100 MB in the last minute")
    }

    @Test func networkSaysWhoCarriesIt() {
        #expect(InspectorText.networkSub((12_000, 0), by: [7: (12_000, 0)], target: 1) == "all through one helper")
        #expect(InspectorText.networkSub((6000, 6000), by: [7: (6000, 0), 8: (0, 6000)], target: 1) == "through 2 processes")
        #expect(InspectorText.networkSub((10, 0), by: [:], target: 1) == "quiet right now")
        #expect(InspectorText.networkSub(nil, by: [:], target: 1) == "takes a few seconds")
        #expect(InspectorText.networkSub((2048, 1024), by: [1: (2048, 1024)], target: 1) == "2 KB/s down, 1 KB/s up")
    }

    @Test func anUnfinishedCheckIsNeitherPassNorFailure() {
        #expect(InspectorText.integrity(ok: true, message: "x").hasPrefix("Yes"))
        #expect(InspectorText.integrity(ok: false, message: "codesign unavailable.") == "Pulse could not check it.")
        #expect(InspectorText.integrity(ok: false, message: "/a/b: code object is not signed at all") == "It has no signature to compare with.")
        #expect(InspectorText.integrity(ok: false, message: "/a/b: a sealed resource is missing or invalid") == "No. It does not match its signature: a sealed resource is missing or invalid")
    }

    @Test func firstSeenHasNoMadeUpDate() {
        #expect(InspectorText.firstSeen(Date(timeIntervalSince1970: 0), known: true) == "Before Pulse was installed")
        #expect(InspectorText.firstSeen(nil, known: false) == "Reading"); #expect(InspectorText.firstSeen(nil, known: true) == "Not recorded")
    }

    @Test func startTimeIsReadOrShownAsIs() {
        #expect(InspectorText.started("—") == "Unknown")
        #expect(InspectorText.started("Mon Dec 21 09:14:02 2026").contains("2026"))
        #expect(InspectorText.started("sometime") == "sometime")
    }
}
