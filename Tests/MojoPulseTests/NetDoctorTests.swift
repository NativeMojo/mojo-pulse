import Foundation
import Testing
@testable import MojoPulse

/// Each known problem goes in as numbers, and the right cause and the right
/// advice have to come out.
@MainActor @Suite struct NetDoctorTests {
    private func f(_ kind: String) -> TestFacts { NetSamples.facts(kind) }
    private func tries(_ f: TestFacts, _ h: NetHints = NetHints()) -> [NetTry] { NetDoctor.tries(NetDoctor.diagnose(f), f, h) }

    @Test(arguments: [("", NetProblem.none), ("good", .none), ("wifi", .wifi), ("weak", .weakSignal), ("band", .slowBand), ("cable", .cable), ("line", .line), ("provider", .provider), ("loss", .loss), ("offline", .offline), ("router", .router), ("busy", .busyMac), ("vpn", .vpn), ("dns", .dns), ("signin", .signIn), ("fail", .blocked), ("quick", .none)])
    func findsEachProblem(_ kind: String, _ want: NetProblem) {
        let facts = f(kind); #expect(NetDoctor.diagnose(facts).problem == want)
        #expect(tries(facts).isEmpty == (want == .none))
        #expect(!TestStory(facts).head.title.isEmpty)
    }

    @Test func crowdedChannelNamesTheFreeOne() {
        let t = tries(f("wifi"))
        #expect(t.map(\.title) == ["Change your router’s channel from 36 to 149", "Move closer, or raise the router off the floor", "Use a cable for big downloads"])
        #expect(t[0].text == "6 nearby networks share channel 36 with you. Nobody near you uses 149.")
        #expect(t[1].text == "Your signal is fair here. One wall less can make a big difference.")
    }

    @Test func fullLineGetsNumbersForTheRouter() {
        let t = tries(f("line"), NetHints(sender: "iCloud Drive", sent: 1_100_000_000))
        #expect(t[0].title == "Turn on “Smart Queue” in your router")
        #expect(t[0].text.contains("Set it to 550 Mbps down and 75 up"))
        #expect(t[1].text == "iCloud Drive sent the most from this Mac today, 1.1 GB.")
        #expect(NetDoctor.diagnose(f("line")).way == .up)
    }

    /// The old test told people to buy a router when it was the Wi-Fi in between.
    @Test func delayBeforeTheRouterIsWiFiNotTheRouter() {
        var x = f(""); x.down = StepDelay(router: 130, provider: 136, internet: 150)
        #expect(NetDoctor.diagnose(x).problem == .wifi)
        x.wifi = false; x.link = AirLink(); x.cable = CableSpeed(now: 1000, can: 1000)
        #expect(NetDoctor.diagnose(x).problem == .router)
    }

    /// Routers answer pings last when busy. If the internet itself still answers
    /// quickly, nothing is held up.
    @Test func aRouterThatOnlyAnswersPingsLateIsFine() {
        var x = f(""); x.down = StepDelay(router: 190, provider: 22, internet: 40)
        #expect(NetDoctor.diagnose(x).problem == .none)
        #expect(x.added(.down).router! <= 22)
        // Late answers from the router while the line is full too: a strong link
        // that could carry far more is not where data waits.
        x = f("line"); x.downMbps = 95; x.usualDown = 95; x.up = StepDelay(router: 190, provider: 228, internet: 240); x.upMbps = 20; x.usualUp = 20
        #expect(NetDoctor.diagnose(x).problem == .line)
    }

    /// Measured on a real Mac: near the limit of its Wi-Fi link, with a provider
    /// that answers pings ahead of everything else.
    @Test func aQuickAnswerFromTheProviderDoesNotHideSlowWiFi() {
        var x = TestFacts(); x.link = AirLink(rssi: -54, noise: -94, rate: 1152, band: .six, channel: 69, width: 160, kind: "Wi-Fi 7"); x.sharing = 3; x.free = AirFree(channel: 5, others: 0); x.vpn = true
        x.idle = StepDelay(router: 6.9, provider: 24.6, internet: 20.7); x.down = StepDelay(router: 108.3, provider: 58.4, internet: 106.2); x.up = StepDelay(router: 15.9, provider: 75.9, internet: 77.5)
        x.routerLoss = Loss(lost: 0, sent: 198); x.internetLoss = Loss(lost: 0, sent: 198); x.downMbps = 697; x.upMbps = 118; x.dnsMs = 25; x.others = 0
        let d = NetDoctor.diagnose(x); #expect(d.problem == .wifi && d.also == [.line]); #expect(TestStory(x).picture(PathNames()).nodes.map(\.value) == ["", "1,152 Mbps", "+86 ms", "+0 ms", "+0 ms"])
        print("LIVE", TestStory(x).head.text, NetDoctor.tries(d, x).map(\.title))
    }

    @Test func oneLostPacketIsNotAProblem() {
        var x = f(""); x.internetLoss = Loss(lost: 2, sent: 120); #expect(NetDoctor.diagnose(x).problem == .none)
        x.internetLoss = Loss(lost: 9, sent: 120); #expect(NetDoctor.diagnose(x).problem == .loss)
        // Lost before the router as well: the air, not the provider.
        x.routerLoss = Loss(lost: 10, sent: 120); #expect(NetDoctor.diagnose(x).problem == .wifi)
    }

    @Test func noRouterNumbersWhenTheyWouldBeWrong() {
        #expect(NetDoctor.queue(f("busy")) == nil); #expect(NetDoctor.queue(f("wifi")) == nil); #expect(NetDoctor.queue(f("vpn")) == nil)
        #expect(NetDoctor.queue(f("line"))! == (550, 75))
        var slow = f("line"); slow.downMbps = 22; slow.upMbps = 1.2; #expect(NetDoctor.queue(slow)! == (15, 1))
    }

    @Test func bothHalvesSlowTellsTheLongerOneFirst() {
        var x = f("line"); x.up = StepDelay(router: 60, provider: 270, internet: 290); x.link.rssi = -64; x.link.rate = 390
        let d = NetDoctor.diagnose(x); #expect(d.problem == .line); #expect(d.also == [.wifi])
        x.up = StepDelay(router: 250, provider: 300, internet: 320); #expect(NetDoctor.diagnose(x).problem == .wifi)
    }

    @Test func missingAnswersFindNothingRatherThanSomething() {
        #expect(NetDoctor.diagnose(TestFacts()).problem == .none)
        var x = TestFacts(); x.downMbps = 80; x.upMbps = 10; #expect(NetDoctor.diagnose(x).problem == .none)
        #expect(!TestStory(x).checks.isEmpty)
    }

    @Test func saysWhenItHelped() {
        let was = f("wifi"), now = f("good"); #expect(NetDoctor.helped(now, before: was, apart: 1320))
        #expect(!NetDoctor.helped(now, before: was, apart: 3 * 86_400)); #expect(!NetDoctor.helped(was, before: was, apart: 60)); #expect(!NetDoctor.helped(now, before: f("busy"), apart: 60))
        let s = TestStory(now, before: was)
        #expect(s.head.title == "That helped. Nothing is slow now"); #expect(s.moved == "You moved from channel 36 to 149")
        #expect(s.changes == [.init(title: "Download", before: "312", after: "648", unit: "Mbps"), .init(title: "Delay when busy", before: "98", after: "40", unit: "ms"), .init(title: "Networks on your channel", before: "6", after: "0", unit: "others")])
        #expect(s.head.text == "Twice as fast as the test before, and close to the best this network has done.")
    }

    @Test func picturesMatchTheDesign() {
        let n = PathNames(network: "Home Wi-Fi", linkSub: "5 GHz, channel 36", router: "192.168.1.1", provider: "Example Fiber")
        let w = TestStory(f("wifi")).picture(n)
        #expect(w.nodes.map(\.value) == ["", "480 Mbps", "+74 ms", "+2 ms", "+4 ms"]); #expect(w.nodes[1].caption == "Wi-Fi link, was 1,080"); #expect(w.nodes[1].state == .slow)
        #expect(w.head.text == "312 Mbps came through. This network has reached 655 before. Your router and provider kept up.")
        #expect(w.foot.map(\.text) == ["312 Mbps down", "84 Mbps up", "0% lost", "Used 740 MB"])
        let l = TestStory(f("line")).picture(n)
        #expect(l.nodes.map(\.value) == ["", "Strong", "+3 ms", "+214 ms", "240 ms"]); #expect(l.nodes[3].state == .slow)
        #expect(l.head.text == "The delay goes from 18 to 240 ms. Calls stutter and games lag, even though both speeds are fine.")
        let x = TestStory(f("fail")).picture(n); #expect(x.nodes[4].value == "Blocked"); #expect(x.nodes[4].state == .slow); #expect(x.nodes[2].value == "6 ms")
        let g = TestStory(f("good")).picture(n); #expect(g.nodes.map(\.value) == ["", "1,200 Mbps", "+9 ms", "+6 ms", "+22 ms"])
    }

    @Test func slowWithoutTrafficShowsThatDelay() {
        let n = PathNames(network: "Home Wi-Fi", linkSub: "5 GHz, channel 36", router: "192.168.1.1", provider: "Example Fiber")
        let v = TestStory(f("vpn")).picture(n); #expect(v.nodes.map(\.value) == ["", "1,080 Mbps", "5 ms", "140 ms", "160 ms"]); #expect(v.nodes[3].caption == "Through the VPN")
        #expect(tries(f("vpn")).count == 2)
        #expect(TestStory(f("provider")).picture(n).nodes[3].value == "160 ms")
    }

    @Test func checksSayTheSameAsTheDesign() {
        let c = Dictionary(uniqueKeysWithValues: TestStory(f("wifi")).checks.map { ($0.id, $0) })
        #expect(TestStory(f("wifi")).checks.map(\.id) == ["signal", "air", "down", "up", "delay", "loss", "names", "apps"])
        #expect(c["signal"]!.value == "Fair"); #expect(c["signal"]!.word == "Could be better"); #expect(c["air"]!.text == "6 others on channel 36"); #expect(c["air"]!.word == "Slows you down")
        #expect(c["down"]!.text == "Half of your usual 640 Mbps on this network"); #expect(c["up"]!.word == "As usual"); #expect(c["delay"]!.value == "98 ms"); #expect(c["delay"]!.word == "Uneven")
        #expect(c["names"]!.text == "Your router answers these"); #expect(c["apps"]!.text == "They used 2 Mbps during the test")
        let d = TestStory(f("line")).checks; #expect(d.first { $0.id == "delay" }!.word == "Too slow for calls"); #expect(d.first { $0.id == "loss" }!.text == "A little, past your router")
        for k in ["", "wifi", "line", "quick", "cable", "vpn"] { for t in TestStory(f(k)).checks { #expect(!t.numbers.isEmpty, "\(k) \(t.id)") } }
    }

    /// The copied report is for a stranger: no names, no addresses.
    @Test func reportKeepsPrivateThingsOut() {
        var x = f("line"); x.resolver = "192.168.1.1"; x.vpn = true; x.vpnName = "Acme Corp VPN"; x.otherApp = "Secret App"
        let t = ProviderReport.text(TestStory(x), at: Date(), provider: "Example Fiber")
        for w in ["Home Wi-Fi", "192.168", "203.0.113", "Acme", "Secret App"] { #expect(!t.contains(w)) }
        #expect(t.contains("Upload: 84 Mbps")); #expect(t.contains("Response, while uploading: router 9 ms, first provider hop 228 ms, internet 240 ms"))
    }

    @Test func blocksAreToldApart() {
        typealias E = SpeedTestEngine
        #expect(E.block(quick: false, router: true, internet: true, web: .open, servers: true) == nil)
        #expect(E.block(quick: false, router: true, internet: true, web: .open, servers: false) == .servers)
        #expect(E.block(quick: true, router: true, internet: true, web: .open, servers: false) == nil)
        #expect(E.block(quick: false, router: true, internet: false, web: .page, servers: false) == .signIn)
        #expect(E.block(quick: false, router: true, internet: false, web: .nothing, servers: false) == .offline)
        #expect(E.block(quick: false, router: false, internet: false, web: .nothing, servers: false) == .router)
        // Some networks drop pings but load pages.
        #expect(E.block(quick: true, router: false, internet: false, web: .open, servers: false) == nil)
    }

    @Test func signInPagesAreRecognized() {
        #expect(SignInCheck.judge("HTTP/1.0 200 OK\r\n\r\n<HTML><BODY>Success</BODY></HTML>") == .open)
        #expect(SignInCheck.judge("HTTP/1.1 302 Found\r\nLocation: http://login.example\r\n\r\n") == .page)
        #expect(SignInCheck.judge("HTTP/1.1 200 OK\r\n\r\n<html>Welcome, accept our terms</html>") == .page)
        #expect(SignInCheck.judge("HTTP/1.1 511 Network Authentication Required\r\n\r\n") == .page)
        #expect(SignInCheck.judge("") == .nothing); #expect(SignInCheck.judge("HTTP/1.1 503 Busy\r\n\r\n") == .nothing)
    }

    // MARK: Usual, per network

    @Test func usualComesFromTheSameNetwork() {
        let now = Date(); func t(_ d: Double, _ ssid: String, _ ago: Double) -> SpeedTestResult { var x = f(""); x.downMbps = d; return NetSamples.test(x, now.addingTimeInterval(-ago), ssid: ssid) }
        let b = TestBook([t(600, "Home", 300), t(640, "Home", 200), t(620, "Home", 100), t(20, "Cafe", 50)])
        #expect(TestBook.usual(b.on("Home")).down == 620); #expect(TestBook.usual(b.on("Home")).best == 640); #expect(TestBook.usual(b.on("Cafe")).down == nil)
    }

    /// Tests kept by older versions have none of the new facts and still get a fair answer.
    @Test func oldTestsAreJudgedAgain() throws {
        let json = #"{"id":"3F2504E0-4F89-41D3-9A0C-0305E82C3301","at":780000000,"interfaceKind":"Wi-Fi","ssid":"Home","rssi":-58,"noise":-94,"txRateMbps":86,"channel":"ch 36 · 80 MHz","gatewayIP":"192.168.1.1","downMbps":310,"upMbps":84,"dataUsedMB":700,"inetIdleMs":18,"inetLoadedDownMs":140,"inetLoadedUpMs":60,"gwIdleMs":6,"gwLoadedDownMs":120,"gwLoadedUpMs":40,"lossPctGateway":0.8,"lossPctInternet":1.6,"resolverIP":"192.168.1.1","dnsResolverMs":14,"verdictStatus":"problem","culprit":"router","headline":"Your router chokes","findings":[]}"#
        let d = JSONDecoder(); d.dateDecodingStrategy = .deferredToDate; let r = try d.decode(SpeedTestResult.self, from: Data(json.utf8)), b = TestBook([r]), x = b.facts(r)
        #expect(x.link.channel == 36); #expect(x.link.band == .five); #expect(x.link.width == 80); #expect(x.link.rate == nil)
        #expect(NetDoctor.diagnose(x).problem == .wifi); #expect(b.story(r).label == "Wi-Fi was the limit")
    }

    @Test func newResultsKeepTheirFacts() throws {
        let r = NetSamples.test(f("line"), Date()), back = try JSONDecoder().decode(SpeedTestResult.self, from: JSONEncoder().encode(r))
        #expect(back.facts == r.facts); #expect(back.culprit == "line"); #expect(back.verdictStatus == "problem")
    }

    // MARK: The running test

    @Test func timeLeftOnlyGoesDown() {
        var last = 99; for (s, t) in [(TestRun.Stage.link, 0.0), (.link, 0.5), (.path, 1), (.path, 9), (.idle, 0), (.idle, 4), (.download, 0), (.download, 5), (.upload, 0), (.upload, 10)] { let l = SpeedTestEngine.left(s, for: t, quick: false); #expect(l.seconds <= last); last = l.seconds; #expect((0...1).contains(l.progress)) }
        #expect(SpeedTestEngine.left(.link, for: 0, quick: false).seconds <= 30); #expect(SpeedTestEngine.left(.idle, for: 5, quick: true).progress > 0.98)
    }

    @Test func runningStepsReadLikeTheDesign() {
        let r = TestRun(stage: .download, link: AirLink(rssi: -52, rate: 1080, band: .five, channel: 36), sharing: 6, now: StepDelay(router: 31, provider: 39, internet: 46), idle: 18, dnsMs: 14, down: 612)
        #expect(r.steps.map(\.text) == ["Strong, 5 GHz, link at 1,080 Mbps", "6 others on your channel", "18 ms", "14 ms", "612 Mbps so far", "Next", "Measured along the way"])
        #expect(r.steps.map(\.mark) == [.ok, .watch, .ok, .ok, .now, .wait, .wait]); #expect(r.picture(PathNames()).head.title == "612")
    }

    @Test func otherAppsAreAveraged() {
        let o = SpeedTestEngine.others([["Dropbox": 100, "Mail": 1], ["Dropbox": 300]]); #expect(o.mbps == 200.5); #expect(o.app == "Dropbox"); #expect(SpeedTestEngine.others([]).mbps == nil)
    }
}

@MainActor @Suite struct AirTests {
    private func n(_ b: WiFiBand, _ c: Int, _ w: Int = 20, _ r: Int = -60, _ name: String? = nil) -> AirNet { AirNet(band: b, channel: c, width: w, rssi: r, name: name) }

    @Test func wideChannelsCoverTheirNeighbors() {
        #expect(Air.span(44, 80, .five) == 36...48); #expect(Air.span(149, 80, .five) == 149...161); #expect(Air.span(100, 160, .five) == 100...128); #expect(Air.span(6, 20, .two) == 4...8); #expect(Air.span(37, 160, .six) == 33...61)
        #expect(Air.sharing(36, 80, .five, [n(.five, 48), n(.five, 149), n(.five, 40, 80, -88), n(.two, 36)]) == 1)
        #expect(Air.sharing(1, 20, .two, [n(.two, 3), n(.two, 6)]) == 1)
    }

    @Test func ownNetworkIsNotANeighbor() {
        let l = AirLink(rssi: -52, band: .five, channel: 36, width: 80)
        #expect(Air.others([n(.five, 36, 80, -52, "Home"), n(.two, 6, 20, -50, "Home"), n(.five, 36, 80, -70, "Next door")], link: l, name: "Home").map(\.name) == ["Next door"])
        // Without names, the one that is as strong on the same channel is this one.
        #expect(Air.others([n(.five, 36, 80, -54), n(.five, 36, 80, -70)], link: l, name: nil).map(\.rssi) == [-70])
        // One router sending three names counts once.
        #expect(Air.others([n(.five, 36, 80, -70, "A"), n(.five, 36, 80, -70, "A guest"), n(.five, 36, 80, -71, "A tv")], link: l, name: "Home").count == 1)
    }

    @Test func freeChannelIsOneThisMacCanUse() {
        let all = [36, 40, 44, 48, 100, 149].map { AirChannel(band: .five, number: $0) }, l = AirLink(rssi: -52, band: .five, channel: 36, width: 80), crowd = (0..<6).map { n(.five, 36, 80, -60 - $0 * 3) }
        #expect(Air.free(AirRead(link: l, others: crowd, usable: Set(all))) == AirFree(channel: 149, others: 0))
        #expect(Air.free(AirRead(link: l, others: crowd, usable: Set(all.filter { $0.number != 149 }))) == AirFree(channel: 100, others: 0))
        // Nothing is said when moving would not help.
        #expect(Air.free(AirRead(link: l, others: [n(.five, 36)] + [n(.five, 149), n(.five, 100)], usable: Set(all))) == nil); #expect(Air.free(AirRead(link: l, usable: Set(all))) == nil)
    }

    @Test func fasterBandOnlyFromTheSlowOne() {
        let u: Set = [AirChannel(band: .two, number: 1), AirChannel(band: .five, number: 36)]
        #expect(AirRead(link: AirLink(band: .two), usable: u).faster == .five); #expect(AirRead(link: AirLink(band: .five), usable: u).faster == nil); #expect(AirRead(link: AirLink(band: .two), usable: [AirChannel(band: .two, number: 1)]).faster == nil)
    }

    @Test func cableSpeedIsRead() {
        let slow = "en7: flags=8863<UP>\n\tmedia: autoselect (100baseTX <full-duplex>)\n\tstatus: active\n\tsupported media:\n\t\tmedia autoselect\n\t\tmedia 100baseTX\n\t\tmedia 1000baseT\n\t\tmedia 2500Base-T"
        #expect(CableSpeed.parse(slow)?.now == 100); #expect(CableSpeed.parse(slow)?.isSlow == true)
        #expect(CableSpeed.parse("\tmedia: autoselect (10Gbase-T <full-duplex>)")?.now == 10_000); #expect(CableSpeed.parse("\tmedia: autoselect\n\tstatus: active") == nil); #expect(CableSpeed(now: 100, can: 100).isSlow == false)
    }

    @Test func airIsToldInWords() {
        let l = AirLink(rssi: -52, noise: -95, rate: 1080, band: .five, channel: 36, width: 80, kind: "Wi-Fi 6"), usable = Set([36, 149].map { AirChannel(band: .five, number: $0) } + [AirChannel(band: .six, number: 5)])
        let s = AirStory.make(AirRead(link: l, others: (0..<6).map { n(.five, 36, 80, -60 - $0 * 3) } + [n(.six, 37)], usable: usable))
        #expect(s.head.title == "Your channel is crowded"); #expect(s.head.text == "6 other networks use channel 36 too, so you all take turns. Channel 149 is free.")
        #expect(s.tries.map(\.title) == ["Set your router’s 5 GHz channel to 149", "Turn on 6 GHz if your router has it"]); #expect(s.tries[1].text == "This Mac can use it, and only 1 network near you does.")
        #expect(AirStory.rows(l).map(\.1) == ["Strong, -52 dBm", "Low, -95 dBm", "5 GHz, 36", "80 MHz", "Wi-Fi 6", "1,080 Mbps"])
        #expect(AirStory.make(AirRead(link: l, usable: usable)).tries.isEmpty)
        let p = AirPicture.make(AirRead(link: l, others: [n(.five, 165), n(.two, 14), n(.six, 233, 160)], usable: usable), head: s.head, name: "Home")
        for d in p.domes { #expect(d.x > 0 && d.x < AirPicture.width) }
    }

    @Test func strongEarlierToday() {
        let c = Calendar.current, d = c.startOfDay(for: Date()); func at(_ h: Double) -> Date { d.addingTimeInterval(h * 3600) }
        #expect(OverviewWhere() == OverviewWhere(tab: .now)); _ = c
        #expect(OverviewWords.when(strong: [(at(9), -50), (at(14), -75)], now: at(15)) == "this morning"); #expect(OverviewWords.when(strong: [(at(14), -50)], now: at(20)) == "this afternoon")
        #expect(OverviewWords.when(strong: [(at(14.5), -50)], now: at(15)) == "30 minutes ago"); #expect(OverviewWords.when(strong: [(at(9), -72)], now: at(15)) == nil)
    }
}

@MainActor @Suite struct NowStoryTests {
    private let names = PathNames(network: "Home Wi-Fi", linkSub: "5 GHz, channel 36", router: "192.168.1.1", provider: "Example Fiber")
    private func base() -> NetworkReading { var r = NetworkReading(); r.name = "Home Wi-Fi"; r.state = .normal; r.internetMs = 18; r.routerMs = 6; r.usualMs = 21; r.lossPct = 0; r.signal = -52; return r }
    private func live(_ g: Double?, _ p: Double?, _ i: Double?, _ n: Int = 6) -> PathLive { PathLive(rounds: (0..<n).map { _ in .init(at: Date(), router: g, provider: p, internet: i) }) }

    @Test func fine() {
        let s = NowStory.make(base(), live: live(6, 11, 18), names: names, usualRouter: 6)
        #expect(s.picture.head.title == "Working normally"); #expect(s.picture.nodes.map(\.value) == ["", "Strong", "6 ms", "11 ms", "18 ms"]); #expect(s.tries.isEmpty); #expect(s.picture.foot.count == 3)
    }
    @Test func wifiIsSlow() {
        var r = base(); r.signal = -74; let s = NowStory.make(r, live: live(48, 53, 61), names: names, usualRouter: 6, hints: NetHints(wasStrong: "this morning"))
        #expect(s.picture.head.title == "Your Wi-Fi is slowing you down"); #expect(s.picture.head.text == "Answers from your own router take 48 ms, usually 6. Your provider is fine.")
        #expect(s.picture.nodes[1].state == .slow); #expect(s.picture.nodes[3].value == "+5 ms"); #expect(s.tries.first?.text == "The signal is weak where you are now. It was strong this morning."); #expect(s.tries.last?.act == .test)
    }
    @Test func oneSlowAnswerChangesNothing() { #expect(NowStory.make(base(), live: live(300, 305, 320, 1), names: names, usualRouter: 6).picture.head.title == "Working normally") }
    @Test func providerIsSlow() {
        let s = NowStory.make(base(), live: live(6, 150, 164), names: names, usualRouter: 6); #expect(s.picture.head.title == "Your provider is slow right now"); #expect(s.picture.nodes[3].state == .slow)
        var r = base(); r.vpn = true; #expect(NowStory.make(r, live: live(6, nil, 164), names: names, usualRouter: 6).picture.head.title == "Your VPN is slowing you down")
    }
    @Test func offlineTellsWhoseProblemItIs() {
        var r = base(); r.offline = true; r.offlineSince = Date().addingTimeInterval(-720); r.router = .answers(6)
        var s = NowStory.make(r, names: names); #expect(s.picture.nodes[3].state == .out); #expect(s.picture.nodes[3].caption == "For 12 minutes"); #expect(s.tries[0].title.hasPrefix("Unplug the router and modem"))
        r.router = .silent; s = NowStory.make(r, names: names); #expect(s.picture.nodes[2].state == .out); #expect(s.picture.nodes[3].state == .wait); #expect(s.tries[0].title == "Restart the router")
        r.router = .unknown; #expect(NowStory.make(r, names: names).tries.isEmpty)
    }
    @Test func otherStates() {
        var r = base(); r.hasLink = false; #expect(NowStory.make(r, names: names).picture.nodes[1].value == "Not connected")
        r = base(); r.onWiFi = false; #expect(NowStory.make(r, live: live(1, 8, 14), cable: CableSpeed(now: 100, can: 1000), names: names, usualRouter: 1).picture.head.title == "Your network cable is holding you back")
        r = base(); r.state = .off; r.internetMs = nil; r.routerMs = nil; #expect(NowStory.make(r, live: live(6, 11, 18), names: names).picture.head.text.contains("off in Settings"))
        r.state = .learning; let l = NowStory.make(r, names: names); #expect(l.picture.quiet); #expect(l.picture.nodes[2].state == .now); #expect(l.picture.nodes[4].state == .wait)
    }
}

@MainActor @Suite struct NetPastTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_060)
    private func rows(_ n: Int, _ v: (Int) -> Double) -> [MetricRollupRow] { (0..<n).map { let x = v($0); return MetricRollupRow(ts: t0.addingTimeInterval(Double($0) * 60), min: x, avg: x, max: x) } }
    private func find(_ r: NetPast.Rows, wired: Bool = false) -> [NetTrouble] { NetPast.slowTimes(r, usual: 20, usualRouter: 6, line: (80e6, 10e6)) { _ in wired } }

    @Test func causesAreToldApart() {
        var r = NetPast.Rows(internet: rows(60) { (20..<40).contains($0) ? 90 : 20 }, router: rows(60) { _ in 6 }, up: rows(60) { (20..<40).contains($0) ? 9e6 : 1000 })
        #expect(find(r).map(\.kind) == [.line(up: true)]); #expect(find(r)[0].length(Date()) == 1200); #expect(find(r)[0].from == 20 && find(r)[0].to == 90)
        r.up = rows(60) { _ in 1000 }; #expect(find(r).map(\.kind) == [.provider])
        r.router = rows(60) { (20..<40).contains($0) ? 70 : 6 }; r.signal = rows(60) { _ in -75 }; #expect(find(r).map(\.kind) == [.wifi(weak: true)]); #expect(find(r, wired: true).map(\.kind) == [.router])
    }
    @Test func shortBumpsAreLeftOut() {
        #expect(find(.init(internet: rows(60) { $0 % 10 == 0 ? 200 : 20 })).isEmpty); #expect(find(.init(internet: rows(60) { _ in 45 })).isEmpty)
        // A good minute in between does not split one slow time in two.
        #expect(find(.init(internet: rows(60) { (10..<30).contains($0) && $0 != 20 ? 120 : 20 })).count == 1)
    }
    @Test func outagesSayWhatTheRouterDid() {
        let o = [Outage(start: t0.addingTimeInterval(600), end: t0.addingTimeInterval(1800), offline: true)], now = t0.addingTimeInterval(9000)
        func text(_ v: [MetricRollupRow]) -> String { NetPast.outages(o, .init(answered: v), now: now)[0].text }
        #expect(text(rows(30) { _ in 1 }).contains("it was your provider")); #expect(text(rows(30) { _ in 0 }).contains("did not answer either")); #expect(text([]).isEmpty)
        #expect(NetPast.outages(o, .init(), now: now)[0].title(now: now) == "No internet for 20 min")
    }
    @Test func oneNetworkAtATime() {
        let log = NetLog(entries: [.init(at: t0.addingTimeInterval(300), network: "Home"), .init(at: t0.addingTimeInterval(1200), network: ""), .init(at: t0.addingTimeInterval(1500), network: "Cafe")]), all = rows(40) { Double($0) }
        #expect(log.only("Home", all) { $0.ts }.map(\.avg) == (5..<20).map(Double.init)); #expect(log.only("Cafe", all) { $0.ts }.count == 15); #expect(log.only(nil, all) { $0.ts }.count == 40); #expect(!log.covers(t0)); #expect(log.network(at: t0) == nil)
    }
    @Test func oldReadingsAreKeptSmaller() throws {
        let db = try Database.open(at: FileManager.default.temporaryDirectory.appendingPathComponent("past-\(UUID()).sqlite3")), now = Date(), start = Date(timeIntervalSince1970: (now.timeIntervalSince1970 / 600).rounded(.down) * 600 - 8 * 86_400)
        for i in 0..<30 { try db.insertMetricRollup(metric: "net.rtt.inet", ts: start.addingTimeInterval(Double(i) * 60), min: 10, avg: Double(i), max: 90); try db.insertMetricRollup(metric: "cpu", ts: start.addingTimeInterval(Double(i) * 60), min: 1, avg: 1, max: 1) }
        try db.insertMetricRollup(metric: "net.rtt.inet", ts: now, min: 1, avg: 1, max: 1); try db.insertMetricRollup(metric: "net.rtt.inet", ts: now.addingTimeInterval(-40 * 86_400), min: 1, avg: 1, max: 1)
        for _ in 0..<2 { try db.pruneMetricRollups(before: now.addingTimeInterval(-7 * 86_400), longest: now.addingTimeInterval(-31 * 86_400)) }
        #expect(try db.fetchMetricRollups(metric: "cpu", since: .init(timeIntervalSince1970: 0)).isEmpty)
        #expect(try db.fetchMetricRollups(metric: "net.rtt.inet", since: .init(timeIntervalSince1970: 0)).map(\.avg) == [4.5, 14.5, 24.5, 1])
    }
    @Test func theJournalWritesChangesOnce() throws {
        let db = try Database.open(at: FileManager.default.temporaryDirectory.appendingPathComponent("log-\(UUID()).sqlite3")), j = NetJournal(database: db)
        func w(_ s: String?, _ r: Int?) -> WiFiSnapshot { WiFiSnapshot(interfaceName: "en0", ssid: s, security: .wpa3, rssi: r, vpnActive: false, vpnInterface: nil) }
        for i in 0..<30 { j.note(w("Home", -50 - i % 2), wired: true, at: t0.addingTimeInterval(Double(i) * 5)) }; j.note(w(nil, nil), wired: true, at: t0.addingTimeInterval(200)); j.note(w(nil, nil), wired: false, at: t0.addingTimeInterval(205))
        #expect(try db.fetchNetLog().map(\.network) == ["Home", "ethernet"]); #expect(try db.fetchMetricRollups(metric: "wifi.rssi", since: .init(timeIntervalSince1970: 0)).count == 3)
    }
}
