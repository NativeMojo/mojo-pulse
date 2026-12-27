import SwiftUI

/// Test: fills the line for a moment, and says what is in the way.
struct TestTab: View {
    let k: OverviewKit
    @ObservedObject var engine: SpeedTestEngine

    /// What to show: the test somebody picked, or the last one.
    private var shown: (result: SpeedTestResult, book: TestBook)? {
        #if DEBUG
        if let h = NetSamples.tests { return h.first.map { ($0, TestBook(h)) } }
        if PageDrawing.on, NetSamples.network != nil { return nil }
        #endif
        let book = TestBook(engine.history)
        if let id = k.router.overview.test, let r = engine.history.first(where: { $0.id == id }) { return (r, book) }
        if let r = engine.result { return (r, book) }
        // Someone who moved to another network wants to know about this one.
        let here = k.reading.onWiFi ? k.s.wifi.current.ssid ?? "wifi" : "ethernet"
        return book.on(here).first.map { ($0, book) }
    }
    private var run: TestRun? {
        #if DEBUG
        if let r = NetSamples.run { return r }
        #endif
        return engine.phase.isRunning ? engine.live : nil
    }

    var body: some View {
        if let run { running(run) } else if let t = shown { finished(t.result, t.book) } else { fresh }
    }

    // MARK: Before the first one

    private var fresh: some View {
        PKPage(k.reading.name, k.reading.subtitle, flush: true, tabs: k.tabs) { PKTool("Test my network", "gauge.with.needle", .main, action: k.test).disabled(!k.reading.hasLink) } content: {
            OverviewBody {
                PathStage(picture: PathPicture(head: .init(icon: "gauge.with.needle", tone: .now, title: "Find out what is slowing you down", text: "Pulse fills your connection for 20 seconds and watches where it gets stuck."), nodes: k.names.nodes(), quiet: true))
            } content: {
                PKColumns {
                    PKSection("What the test looks at") { PKCard {
                        look("wifi", k.reading.onWiFi ? "Your Wi-Fi" : "Your cable", k.reading.onWiFi ? "Signal, band, crowding" : "Its speed"); look("gauge.with.needle", "Your speed", "Down and up"); look("pulse", "How it holds up when busy", "For calls and games"); look("exclamationmark.triangle", "Lost data", "At every step"); look("magnifyingglass", "Looking up site names", "DNS", last: true)
                    } }
                    PKSection("Good to know") { PKCard {
                        know("clock", "Takes about 30 seconds"); know("flow", "Moves up to 1 GB", "On a phone hotspot, use Quick check instead"); know("arrow.clockwise", "Quick check moves almost nothing", "It checks Wi-Fi, router and delay, not your speed"); know("globe", "Test servers", "Cloudflare if Apple’s do not answer", value: "Apple", last: true)
                    } }
                }
            }
        }
    }
    private func look(_ i: String, _ t: String, _ v: String, last: Bool = false) -> some View { PKRow(t, v, last: last) { PKIcon(i, size: 13).foregroundStyle(PK.blue) } }
    private func know(_ i: String, _ t: String, _ s: String = "", value: String = "", last: Bool = false) -> some View { PKRow(t, value, sub: s, last: last) { PKIcon(i, size: 13).foregroundStyle(PK.ink2) } }

    // MARK: Running

    private func running(_ r: TestRun) -> some View {
        PKPage(k.reading.name, "Testing now", flush: true, tabs: k.tabs) { PKTool("Stop", "xmark") { engine.cancelAndReset() } } content: {
            OverviewBody { PathStage(picture: r.picture(k.names)) } content: {
                let up = r.stage == .upload, top = NetSlots.top(r.line.compactMap { $0 }.max() ?? 0, atLeast: up ? 20 : max(100, r.usualDown ?? 0))
                if r.quick { steps(r) } else {
                    PKColumns {
                        PKSection(up ? "Upload speed, testing now" : "Download speed, testing now", note: (up ? r.up : r.down).map { PathText.speed($0) } ?? "", beside: true) {
                            let from = Date(timeIntervalSinceReferenceDate: 0), to = Date(timeIntervalSinceReferenceDate: 10)
                            ChartCard(spec: ChartSpec(lines: [ChartLine(r.line, up ? PK.up : PK.down, from: from, to: to)], span: 10, end: to, top: top, scale: [(1, PathText.speed(top))],
                                                      guide: up ? nil : r.usualDown.map { .init(value: $0, text: "Your usual, \(PathText.speed($0))", under: true) }, tip: true),
                                      name: up ? "Upload speed so far" : "Download speed so far", marks: ChartMark.even(["Start", "10 sec"]), when: { "after \(Int($0.timeIntervalSince(from).rounded())) sec" }, say: { PathText.speed($0) })
                        }
                        steps(r)
                    }
                }
            }
        }
    }
    private func steps(_ r: TestRun) -> some View {
        let all = r.steps
        return PKSection("Step by step") { PKCard { ForEach(all) { s in
            HStack(spacing: 11) {
                Group {
                    switch s.mark {
                    case .ok: Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(PK.green)
                    case .watch: Image(systemName: "exclamationmark.triangle").font(.system(size: 12, weight: .semibold)).foregroundStyle(PK.amber)
                    case .now: TurningRing()
                    case .wait: Circle().strokeBorder(PK.ink3, lineWidth: 1.5).frame(width: 7, height: 7)
                    }
                }
                .frame(width: 18).accessibilityHidden(true)
                Text(s.title).fontWeight(s.mark == .wait ? .regular : .semibold).foregroundStyle(s.mark == .wait ? PK.ink2 : PK.ink).lineLimit(1).fixedSize()
                Text(s.text).monospacedDigit().foregroundStyle(PK.ink2).lineLimit(1).minimumScaleFactor(0.85).frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, 14).frame(height: 35).background(s.mark == .now ? PK.soft : .clear)
            .overlay(alignment: .bottom) { if s.id != all.last?.id { PK.line.frame(height: 1) } }.accessibilityElement(children: .combine)
        } } }
    }

    // MARK: What it found

    private func finished(_ r: SpeedTestResult, _ book: TestBook) -> some View {
        let old = k.router.overview.test != nil, story = book.story(r), f = story.facts, tries = NetDoctor.tries(story.found, f, old ? NetHints() : k.hints), blocked = f.block != nil, here = book.on(r.network).filter { !blocked || $0.id != r.id && $0.facts?.block == nil }
        return PKPage(r.networkName, blocked ? here.first.map { "Last tested \(NetText.day($0.at))" } ?? subtitle(r, story) : subtitle(r, story), flush: true, tabs: k.tabs) {
            PKTool(f.quick ? "Test my network" : "Test again", "gauge.with.needle", .main, action: k.test)
            if f.quick { PKTool("Check again", "arrow.clockwise") { k.router.overview = OverviewWhere(tab: .test); engine.run(quick: true) } } else if f.block == nil, story.found.problem != .none { CopyTool { k.copy(story, r.at) } }
        } content: {
            OverviewBody { PathStage(picture: story.picture(names(r))) } content: {
                if !tries.isEmpty { TryList(tries, note: f.block == nil && !f.quick ? "Then test again. Pulse tells you if it helped." : "Best first") { k.act($0, story: story, at: r.at) } }
                if !story.changes.isEmpty {
                    PKSection("Before and after", note: story.moved) { HStack(spacing: 12) { ForEach(story.changes, id: \.title) { BeforeAfter(change: $0) } } }
                } else if !blocked, !story.checks.isEmpty { CheckList(checks: story.checks).id(r.id) }
                if !here.isEmpty { past(book, here, !blocked ? "On \(r.networkName)" : "From before") }
            }
        }
    }
    private func past(_ book: TestBook, _ all: [SpeedTestResult], _ note: String) -> some View {
        PastTests(tests: all, book: book, note: note) { r in k.router.open(.network) { $0.overview = OverviewWhere(tab: .test, test: r.id) } }
    }
    private func subtitle(_ r: SpeedTestResult, _ s: TestStory) -> String {
        let when = NetText.when(r.at, alwaysTime: true), low = when.hasPrefix("Today") || when.hasPrefix("Yesterday") ? when.prefix(1).lowercased() + when.dropFirst() : "on \(when)"
        return "\(s.facts.quick ? "Checked" : "Tested") \(low)"
    }
    /// The steps as they were when this test ran.
    private func names(_ r: SpeedTestResult) -> PathNames {
        var n = k.names; let f = r.facts
        n.wifi = r.interfaceKind == "Wi-Fi"; n.network = r.networkName; n.router = r.gatewayIP ?? n.router; n.provider = r.isp ?? n.provider
        if let l = f?.link, n.wifi { n.linkSub = PathNames.link(l) } else if f == nil { n.linkSub = r.channel.map { $0.replacingOccurrences(of: "ch ", with: "channel ").components(separatedBy: " · ").first ?? $0 } ?? "" }
        return n
    }
}

struct CopyTool: View {
    let copy: () -> Void
    @State private var done = false
    var body: some View { PKTool(done ? "Copied" : "Copy for your provider", done ? "checkmark" : "square.on.square") { copy(); done = true; Task { try? await Task.sleep(for: .seconds(2)); done = false } } }
}

private struct TurningRing: View {
    @State private var on = false
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        ZStack { Circle().stroke(PK.blue.opacity(0.25), lineWidth: 2); Circle().trim(from: 0, to: 0.28).stroke(PK.blue, style: StrokeStyle(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(on ? 360 : 0)) }
            .frame(width: 12, height: 12).onAppear { guard !still, !PageDrawing.on else { return }; withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { on = true } }
    }
}

private struct BeforeAfter: View {
    let change: TestStory.Change
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(change.title).font(.system(size: 12)).foregroundStyle(PK.ink2).lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Text(change.before).font(.system(size: 15)).strikethrough().foregroundStyle(PK.ink3); Text(change.after).font(.system(size: 24, weight: .bold)).kerning(-0.4).foregroundStyle(PK.greenInk); Text(change.unit).font(.system(size: 12.5)).foregroundStyle(PK.ink2)
            }
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 16).padding(.vertical, 13).frame(maxWidth: .infinity, alignment: .leading).haloSurface(14)
        .accessibilityElement(children: .ignore).accessibilityLabel("\(change.title): \(change.before) before, \(change.after) \(change.unit) now")
    }
}
