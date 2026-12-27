import Foundation
import Testing
@testable import MojoPulse

private func route(_ v4: [String], _ v6: [String] = []) -> WebRoute {
    WebRoute(v4: v4.enumerated().map { .init(host: "4-\($0.offset)", link: $0.element) }, v6: v6.enumerated().map { .init(host: "6-\($0.offset)", link: $0.element) })
}

@Suite("What the VPN carries") @MainActor struct WebRouteTests {
    @Test func aVPNForSomeAddressesCarriesNoWeb() {
        #expect(route(["en0", "en0", "en0"]).tunnel == nil)
        #expect(VPNWatch().use(["utun4"], route(["en0", "en0"])) == (.some, "utun4"))
    }
    @Test func aFullVPNCarriesEverything() {
        #expect(VPNWatch().use(["utun6"], route(["utun6", "utun6"])) == (.web, "utun6"))
        #expect(VPNWatch().use(["ipsec0"], route(["ipsec0"], ["ipsec0"])) == (.web, "ipsec0"))
    }
    @Test func oneAddressAroundItIsEnoughForANo() {
        #expect(VPNWatch().use(["utun6"], route(["utun6", "en0", "utun6"])).use == .some)
    }
    @Test func ofTwoVPNsTheOneWithTheWebCounts() {
        #expect(VPNWatch().use(["utun4", "utun9"], route(["utun9", "utun9"])) == (.web, "utun9"))
    }
    @Test func noVPNAsksNothing() {
        #expect(VPNWatch().use([], { Issue.record("must not ask"); return route([]) }()).use == .none)
    }
    @Test func withoutARouteNothingIsPromised() {
        #expect(VPNWatch().use(["utun4"], route([])).use == .some)
        #expect(VPNWatch().use(["utun4"], route([], ["utun4"])).use == .web, "a network with only the newer addresses")
    }

    @Test func newerAddressesAroundTheVPNAreLookedInto() async throws {
        var asked: [String] = [], open = true
        let w = VPNWatch { asked.append($0); return open }, r = route(["utun6"], ["utun6", "en0"]), t = Date()
        #expect(w.use(["utun6"], r, now: t).use == .web, "no alarm before it is known")
        for _ in 0..<100 where w.use(["utun6"], r, now: t).use == .web { try await Task.sleep(for: .milliseconds(5)) }
        #expect(w.use(["utun6"], r, now: t).use == .some && asked == ["6-1"])
        // The VPN's own block was switched on: found out the next time it looks.
        open = false
        _ = w.use(["utun6"], r, now: t + 301)
        for _ in 0..<100 where w.use(["utun6"], r, now: t + 302).use == .some { try await Task.sleep(for: .milliseconds(5)) }
        #expect(w.use(["utun6"], r, now: t + 302).use == .web && asked.count == 2)
    }

    @Test func macOSNamesALinkAndQuickly() {
        let t = Date(), r = WebRoute.now(), ms = Date().timeIntervalSince(t) * 1000
        #expect((r.v4 + r.v6).allSatisfy { !$0.link.isEmpty } && ms < 100)
        print("LIVE route", r.v4.map(\.link), r.v6.map(\.link), "\(ms) ms")
    }
}

@Suite("Open Wi-Fi with a VPN") @MainActor struct OpenWiFiTests {
    private func cafe(_ vpn: VPNUse, _ security: WiFiSecurity = .none) -> WiFiSnapshot { WiFiSnapshot(interfaceName: "en0", ssid: "Café", security: security, rssi: -50, vpn: vpn, vpnInterface: vpn == .none ? nil : "utun4") }

    @Test func onlyAVPNThatCarriesTheWebKeepsItQuiet() {
        let d = InsecureNetworkDetector()
        #expect(d.evaluate(signals: signals(wifi: cafe(.none))) != nil && d.evaluate(signals: signals(wifi: cafe(.some))) != nil)
        #expect(d.evaluate(signals: signals(wifi: cafe(.web))) == nil && d.evaluate(signals: signals(wifi: cafe(.some, .wpa3))) == nil)
    }
    @Test func theSafetyCheckAgrees() {
        #expect(NetworkSafetyEngine.vpnCheck(cafe(.some), egress: nil).status == .fail && NetworkSafetyEngine.vpnCheck(cafe(.none), egress: nil).status == .fail)
        #expect(NetworkSafetyEngine.vpnCheck(cafe(.web), egress: nil).status == .pass && NetworkSafetyEngine.vpnCheck(cafe(.some, .wpa3), egress: nil).status == .info)
    }
    @Test func theSecurityPageAgrees() {
        let r = NetworkSafetyReport(ssid: "Café", onWiFi: true, verdict: .caution, headline: "", checks: [])
        guard case .open = SecurityWiFi.make(r, now: cafe(.some), trusted: false) else { Issue.record("this Wi-Fi is not covered"); return }
        #expect(SecurityWiFi.make(r, now: cafe(.web), trusted: false) == .vpn(name: "Café"))
    }
}

@Suite("The dot in the menu bar") @MainActor struct MenuDotTests {
    @Test func theColorIsAboutAlertsOnly() {
        for ring in [false, true] {
            #expect(MenuDot(nil, protects: ring, calm: .green).look == .green && MenuDot(nil, protects: ring, calm: .system).look == .system)
            #expect(MenuDot(.watch, protects: ring, calm: .system).look == .yellow && MenuDot(.issue, protects: ring, calm: .system).look == .red)
        }
    }
    @Test func theRingIsAboutTheVPNOnly() {
        for s in [IncidentSeverity.watch, .issue, nil] { #expect(MenuDot(s, protects: true, calm: .green).ring && !MenuDot(s, protects: false, calm: .green).ring) }
    }
    @Test func onlyTheSystemColorFollowsTheMenuBar() {
        #expect(MenuDot(nil, protects: true, calm: .system).image.isTemplate && !MenuDot(nil, protects: true, calm: .green).image.isTemplate && !MenuDot(.issue, protects: false, calm: .system).image.isTemplate)
        #expect(MenuDot(nil, protects: true, calm: .green).image.size == MenuDot(.issue, protects: false, calm: .green).image.size)
    }
    @Test func pointingAtItSaysBoth() {
        #expect(MenuDot.says(alert: nil, vpn: .none) == "All is well" && MenuDot.says(alert: nil, vpn: .some) == "All is well. VPN for some traffic")
        #expect(MenuDot.says(alert: nil, vpn: .web) == "All is well. VPN for web traffic" && MenuDot.says(alert: "Sec: Insecure Wi-Fi", vpn: .some) == "Sec: Insecure Wi-Fi. VPN for some traffic")
    }
}

@Suite("What Pulse says about the VPN") @MainActor struct VPNWordsTests {
    private func network(_ vpn: VPNUse, _ place: String? = nil) -> NetworkReading { var r = NetworkReading(); r.name = "Home Wi-Fi"; r.verdict = .safe; r.vpn = vpn; r.vpnPlace = place; return r }
    private func words(_ i: Incident) -> AlertText { AlertText.make(AlertGroup(id: "a", incidents: [i])) }
    private func cafe(_ vpn: VPNUse) -> WiFiSnapshot { WiFiSnapshot(interfaceName: "en0", ssid: "Café", security: .none, rssi: -50, vpn: vpn, vpnInterface: vpn == .none ? nil : "utun4") }

    @Test func theNetworkPageReadsAsDrawn() {
        #expect([VPNUse.none, .some, .web].map { network($0).subtitle } == ["Safe, VPN off", "Safe, VPN for some traffic", "Safe, VPN for web traffic"])
        func line(_ r: NetworkReading) -> String? { r.details.first { $0.0 == "VPN" }?.1 }
        #expect(line(network(.none)) == "Off" && line(network(.some)) == "On, for some traffic. Web pages go straight out")
        #expect(line(network(.web, "Chicago")) == "On, web pages come out in Chicago" && line(network(.web))?.hasPrefix("On, ") == true)
    }
    @Test func openWiFiSaysWhyTheVPNIsNotEnough() throws {
        let some = words(try #require(InsecureNetworkDetector().evaluate(signals: signals(wifi: cafe(.some))))), none = words(try #require(InsecureNetworkDetector().evaluate(signals: signals(wifi: cafe(.none)))))
        #expect(some.step == "Send your web pages through a VPN too" && some.what.hasSuffix("Your VPN is on, but it carries only some traffic. Web pages go straight out over this Wi-Fi."))
        #expect(none.step == "Turn on a VPN" && none.what.hasSuffix("and no VPN is on."))
        let row = HomeReading.row(AlertGroup(id: "a", incidents: [try #require(InsecureNetworkDetector().evaluate(signals: signals(wifi: cafe(.some))))]))
        #expect(row.text == "Café is open, and your VPN carries only some traffic")
    }
    @Test func noVPNClosesAPort() {
        let l = ListenerItem(process: "node", port: 3000, path: "/opt/homebrew/bin/node", command: "node server.js", scriptPath: nil)
        for vpn in [VPNUse.none, .some, .web] {
            let i = UnexpectedListenerDetector().evaluateAll(signals: signals(wifi: cafe(vpn), security: security(listeners: [l])))[0], t = words(i)
            #expect(i.severity == .issue && t.step == "Stop it while you are here" && t.why.hasSuffix("A VPN does not stop that.") == (vpn == .web))
        }
    }
}
