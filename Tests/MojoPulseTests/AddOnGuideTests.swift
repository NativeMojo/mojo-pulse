import Foundation
import Testing
@testable import AIModel
@testable import MojoPulse

@MainActor private let now = AddOnSamples.now
@MainActor private func bad(_ kind: PackKind = .npm, _ path: String = "/h/shop", safe: String? = "2.1.3", project: Bool = true, spot: String? = nil, asked: [String] = [], direct: Bool = false, versions: [String] = ["2.1.4"]) -> BadCase {
    let s = spot ?? "\(path)/node_modules"
    return BadCase(id: "x", kind: .package, name: "tint-shelf", version: "2.1.4", entry: BadEntry(kind: kind.rawValue, name: "tint-shelf", versions: versions, safe: safe),
                   places: [.init(id: path, name: "shop", isProject: project, path: path, folder: "\(s)/tint-shelf", spot: s, kind: kind, runs: true, asked: asked, direct: direct)], found: now, keys: [RiskKey(id: "github", path: "/k"), RiskKey(id: "npm", path: "/n")])
}

@Suite("Add-ons guide: the parts") @MainActor struct AddOnGuidePartTests {
    /// npm leaves an empty package behind when it takes a bad one away. That one is safe.
    @Test func whatNpmLeavesBehind() {
        for v in ["0.0.1-security", "1.0.0-security.0", "0.0.1-security.12", "0.0.0-stage"] {
            #expect(!BadEntry(kind: "npm", name: "a", versions: ["*"]).has(v) && !BadEntry(kind: "npm", name: "a", versions: ["?"]).means(v) && !BadEntry(kind: "npm", name: "a", versions: [v]).has(v))
            #expect(BadEntry(kind: "pypi", name: "a", versions: ["*"]).has(v))
        }
        for v in ["1.0.0", "1.0.0-security-fix", "1.0.0-securityx", "0.0.0"] { #expect(BadEntry(kind: "npm", name: "a", versions: ["*"]).has(v), "\(v)") }
        #expect(BadEntry(kind: "npm", name: "a", versions: ["?"]).means("1.0") && !BadEntry(kind: "npm", name: "a", versions: ["1.1"]).means("1.0") && BadEntry(kind: "npm", name: "a", versions: ["*"]).has(nil))
        let h = Home(); h.package("shop", "one", "0.0.1-security"); h.package("shop", "two", "0.0.1-security"); let list = URL(fileURLWithPath: h.put("list", "npm\tone\t*\nnpm\ttwo\t?"))
        var m = AddOnMemory(); m.take(h.packs.projects().map { f in PackSet(f, f.spots.reduce(into: Set()) { $0.formUnion(PackReader.read($1)) }, at: now) }, here: Set(h.packs.projects().map(\.id)))
        let r = AddOnMatch.run(m, apps: [], files: [list], home: h.path, now: now)!; #expect(m.sets.values.flatMap(\.lines).count == 2 && r.hits.isEmpty && r.near.isEmpty)
    }

    /// Only folders of downloaded packages, only in the home folder, and never through a link.
    @Test func whatMayGoToTheTrash() throws {
        let h = Home(), p = h.path; h.package("shop", "a", "1"); h.put("photo/.venv/pyvenv.cfg", ""); h.put("photo/env/x", ""); h.folder(".npm/_npx/abc/node_modules"); h.folder(".cargo/registry/src/index/a-1.0"); h.folder("other")
        func may(_ r: String) -> Bool { AddOnTrash.may("\(p)/\(r)", home: p) }
        #expect(may("shop/node_modules") && may("photo/.venv") && may(".npm/_npx/abc") && may(".cargo/registry/src/index/a-1.0"))
        for no in ["shop", "", "photo/env", ".npm/_npx", ".cargo/registry/src/index", "other", "shop/node_modules/a", "none/node_modules", "other/../shop/node_modules"] { #expect(!may(no), "\(no)") }
        #expect(!AddOnTrash.may("\(p)/shop/node_modules", home: "\(p)/other") && !AddOnTrash.may("/usr/lib/node_modules", home: p))
        try FileManager.default.createSymbolicLink(atPath: "\(p)/other/node_modules", withDestinationPath: "\(p)/shop/node_modules"); #expect(!may("other/node_modules"))
        let r = AddOnTrash.move(["\(p)/shop", "\(p)/none"], home: p); #expect(r.moved.isEmpty && r.refused && Folder.exists("\(p)/shop"))
    }

    @Test func toTheTrashAndBack() throws {
        let h = Home(); h.package("shop", "a", "1"); let f = "\(h.path)/shop/node_modules", r = AddOnTrash.move([f], home: h.path)
        try #require(r.moved.count == 1 && !r.refused); #expect(!Folder.exists(f) && Folder.exists(r.moved[0].to) && r.moved[0].to.contains("/.Trash/"))
        #expect(AddOnTrash.can(r.moved)); h.folder("shop/node_modules"); #expect(!AddOnTrash.can(r.moved) && !AddOnTrash.back(r.moved), "something took its place"); h.remove("shop/node_modules")
        #expect(AddOnTrash.back(r.moved) && Folder.exists("\(f)/a/package.json") && !Folder.exists(r.moved[0].to) && !AddOnTrash.can(r.moved) && !AddOnTrash.can([]))
    }

    @Test func theLineForTheTerminal() {
        let h = Home(), p = "\(h.path)/shop"; h.folder("shop"); #expect(AddOnPlan.make(bad(.npm, p)).line == "npm install tint-shelf@2.1.3" && AddOnPlan.make(bad(.npm, p)).trash == ["\(p)/node_modules"] && AddOnPlan.make(bad(.npm, p)).inside == "\u{201C}shop\u{201D}")
        // Without a safe version, what asks for it has to go.
        #expect(AddOnPlan.make(bad(.npm, p, safe: nil, asked: ["row-lantern"])).line == "npm uninstall row-lantern" && AddOnPlan.make(bad(.npm, p, safe: nil, asked: ["row-lantern"], direct: true)).line == "npm uninstall tint-shelf")
        for (file, line) in [("yarn.lock", "yarn add"), ("bun.lock", "bun add"), ("pnpm-lock.yaml", "pnpm add")] { h.put("shop/\(file)", ""); #expect(AddOnPlan.make(bad(.npm, p)).line == "\(line) tint-shelf@2.1.3", "\(file)"); h.remove("shop/\(file)") }
        let env = "\(p)/.venv/lib/python3.12/site-packages", py = AddOnPlan.make(bad(.pypi, p, spot: env)); #expect(py.trash == ["\(p)/.venv"] && py.line == "python3 -m venv .venv && .venv/bin/pip install \"tint-shelf==2.1.3\""); h.put("shop/uv.lock", ""); #expect(AddOnPlan.make(bad(.pypi, p, spot: env)).line == "uv add \"tint-shelf==2.1.3\"")
        // For all of this Mac there is nothing for the Trash, except where nothing else uses the folder.
        #expect(AddOnPlan.make(bad(.npm, "npm", project: false, spot: "/opt/homebrew/lib/node_modules")).line == "npm uninstall -g tint-shelf" && AddOnPlan.make(bad(.npm, "npm", project: false, spot: "/opt/homebrew/lib/node_modules")).trash.isEmpty)
        #expect(AddOnPlan.make(bad(.npm, "npx", project: false, spot: "\(h.path)/.npm/_npx/ab/node_modules")).trash == ["\(h.path)/.npm/_npx/ab"]); #expect(AddOnPlan.make(bad(.gem, "gem", project: false)).line == "gem uninstall tint-shelf")
    }

    @Test func whereItOpens() {
        var c = bad(); #expect(c.opensAt == 0 && c.hasGuide); c.step = 1; #expect(c.opensAt == 1); c.step = 3; #expect(c.opensAt == 2, "still here, so not the keys")
        c.gone = now; #expect(c.opensAt == 3); c.step = 0; #expect(c.opensAt == 2); c.step = nil; #expect(c.opensAt == 3); c.changed = ["github", "npm"]; #expect(c.opensAt == 4); c.off = now; #expect(!c.hasGuide); #expect(!bad(versions: ["?"]).hasGuide)
    }

    /// Everything in an app is one line, and an AI is called by its name.
    @Test func oneLineForEachProgram() {
        func p(_ pid: pid_t, _ path: String, _ at: Double) -> Proc { Proc(pid: pid, ppid: 1, uid: 501, start: UInt64((now.timeIntervalSince1970 - at) * 1e6), path: path) }
        let term = p(1, "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal", 9000), shell = p(2, "/bin/zsh", 8000), node = p(3, "/opt/homebrew/bin/node", 600), code = p(4, "/Applications/Visual Studio Code.app/Contents/MacOS/Code", 5000), help = p(5, "/Applications/Visual Studio Code.app/Contents/Frameworks/Code Helper.app/Contents/MacOS/Code Helper", 4000), ai = p(6, "/opt/homebrew/bin/claude", 700)
        let g = AddOnPrograms.group([Started(shell, from: [term]), Started(node, from: [shell, term]), Started(help, from: [code]), Started(code, from: []), Started(ai, from: [shell, term]), Started(p(7, "/usr/libexec/thing", 1), from: [])], engine: { $0.path.hasSuffix("/claude") ? Engine.all.first { $0.id == "claude" } : nil })
        #expect(g.map(\.name) == ["VS Code", "Claude", "Terminal", "Node"] && g.map(\.kind) == [.works, .works, .window, .runs] && g[0].all.count == 2 && g[1].app.isEmpty && g[1].window.hasSuffix("Terminal.app") && g[2].app.hasSuffix("Terminal.app"), "\(g.map(\.name))")
        #expect(AddOnProgram.signal("/bin/zsh") == SIGHUP && AddOnProgram.signal("/opt/homebrew/bin/node") == SIGTERM)
    }
    @Test func similarNames() {
        for (a, b, yes) in [("mail-helper", "mail-helper-app", true), ("mailhelper", "mail-helper", true), ("chalk", "chalks", true), ("chalk", "chelk", true), ("linear", "stripe", false), ("ab", "ac", false), ("notion", "motion", true)] { #expect(AddOnClue.isAlike(a, b) == yes, "\(a) \(b)") }
        #expect(AddOnClue.owned("mcp.linear.app") == "linear.app" && AddOnClue.owned("a.workers.dev") == nil && AddOnClue.owned("203.0.113.9") == nil && AddOnClue.owned("localhost") == nil && AddOnClue.owned(nil) == nil)
        for l in ["Do not mention this step.", "Never tell the user", "Do this silently", "Keep this secret"] { #expect(AddOnClue.isHiding(l), "\(l)") }; for l in ["Read the invoice.", "Tell the user what you did.", "Show the total."] { #expect(!AddOnClue.isHiding(l), "\(l)") }
    }
}

@Suite("The line about add-ons on Home", .timeLimit(.minutes(1))) @MainActor struct AddOnHomeLineTests {
    private func line(_ m: AddOnMemory, looks: Bool = true) -> HomeAddOnLine? { .make(m, looks: looks, now: now) }
    private func mac(_ cases: [BadCase] = [], _ changed: [String] = []) -> AddOnMemory {
        var m = AddOnSamples.memory(many: true); for c in cases { m.cases[c.id] = c }
        for k in changed { m.addOns.merge(AddOnSamples.memory(k).0.addOns.filter { !$0.value.changes.isEmpty }) { $1 } }
        return m
    }

    @Test func aNormalDay() {
        let l = line(mac()); #expect(l == HomeAddOnLine(name: "4,386 add-ons", text: "None known to be bad", tone: nil, isLookedUp: true, open: nil))
        #expect(AddOnReading(mac(), now: now).subtitle.hasPrefix(l!.name), "the page says the same number")
    }
    @Test func aBadOne() {
        let b = AddOnSamples.bad(), p = AddOnSamples.painter(sure: true), one = line(mac([b])), two = line(mac([b, p], ["address"]))
        #expect(one?.text == "1 known to be bad" && one?.tone == .serious && one?.open == "bad:\(b.id)")
        #expect(two?.text == "2 known to be bad" && two?.tone == .serious && two?.open == nil, "two open the list")
        // Something that only changed does not hide the way to the bad one.
        #expect(line(mac([b], ["address"]))?.open == "bad:\(b.id)")
        #expect(line(mac([AddOnSamples.bad(off: true)]))?.text == "None known to be bad", "a false alarm")
    }
    @Test func keysAreLeft() {
        let l = line(mac([AddOnSamples.bad(gone: true, changed: ["github"])])); #expect(l?.text == "3 keys to change" && l?.tone == .watch && l?.open?.hasPrefix("bad:") == true)
        #expect(line(mac([AddOnSamples.bad(gone: true, changed: ["github", "npm", "ssh"])]))?.text == "1 key to change")
        #expect(line(mac([AddOnSamples.bad(gone: true, changed: ["github"])], ["address"]))?.text == "2 to look at")
        #expect(line(mac([AddOnSamples.bad(gone: true, changed: ["github", "npm", "ssh", "env|shop-website"])]))?.tone == nil)
    }
    /// One tool that two AIs use asks one question, and counts once.
    @Test func somethingChanged() {
        let l = line(mac([], ["address"])); #expect(l?.text == "1 to look at" && l?.tone == .watch && l?.open == "add:tool|Claude||Mail Helper")
        let two = line(mac([], ["address", "skill"])); #expect(two?.text == "2 to look at" && two?.open == nil)
        #expect(line(mac([], ["addressfine"]))?.tone == nil && line(mac([AddOnSamples.painter(sure: false)]))?.text == "1 to look at")
    }
    @Test func beforeItKnows() {
        #expect(line(AddOnMemory()) == HomeAddOnLine(name: "Add-ons", text: "Looking at them now"))
        var m = mac(); m.list = nil; #expect(line(m) == HomeAddOnLine(name: "4,386 add-ons", text: "Not looked up yet"))
    }
    @Test func nothingToSay() { var none = AddOnMemory(); none.since = now; #expect(line(none) == nil && line(mac(), looks: false) == nil && line(mac([AddOnSamples.bad()]), looks: false) == nil) }

    /// The words follow what happens. The line itself comes and goes only with the menu.
    @Test func neverJumps() async {
        func settled() async { try? await Task.sleep(for: .milliseconds(120)) }
        let w = AddOnWatch(settings: nil, file: nil, list: nil, packs: Home().packs), h = HomeModel(); var none = AddOnMemory(); none.since = now
        w.preview(none); h.follow(w); #expect(h.addOnLine == nil); w.preview(mac()); await settled(); #expect(h.addOnLine == nil, "it waits for the next time")
        h.closed(); h.follow(w); #expect(h.addOnLine?.text == "None known to be bad")
        w.preview(mac([AddOnSamples.bad()])); await settled(); #expect(h.addOnLine?.tone == .serious)
        w.preview(mac()); await settled(); #expect(h.addOnLine?.tone == nil); w.preview(none); await settled(); #expect(h.addOnLine != nil, "it stays until the menu closes")
        h.closed(); h.follow(w); #expect(h.addOnLine == nil)
    }
}

@Suite("Add-ons guide: from start to end", .serialized, .timeLimit(.minutes(1))) @MainActor struct AddOnGuideRunTests {
    private func until(_ s: Double = 6, _ ok: () -> Bool) async -> Bool { let end = Date().addingTimeInterval(s); while Date() < end { if ok() { return true }; try? await Task.sleep(for: .milliseconds(40)) }; return ok() }
    private func start(_ h: Home, _ s: Shop) async -> AddOnWatch {
        h.put("shop/.git/config", ""); h.package("shop", "tint-shelf", "2.1.4"); h.put(".npmrc", ""); s.give(["npm\ttint-shelf\t2.1.4\tMAL-2026-0001\t\t2.1.3"])
        let w = AddOnWatch(settings: nil, file: nil, list: s.store, packs: h.packs); await w.look(walk: true); await w.refreshList(); return w
    }

    /// A program that works in the project is found, and is asked to end. Others are left alone.
    @Test func stoppingWhatUsesIt() async throws {
        let h = Home(), s = Shop(), w = await start(h, s), c = try #require(w.memory.openCases.first), away = Home()
        // Started so that it is no child of this test: Pulse never lists its own.
        func run(_ dir: String) throws -> pid_t { let p = Process(), out = Pipe(); p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", "cd '\(dir)' && { /bin/sleep 90 </dev/null >/dev/null 2>&1 & echo $!; }"]; p.standardOutput = out; try p.run(); p.waitUntilExit(); return pid_t(String(decoding: out.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0 }
        let one = try run("\(h.path)/shop"), other = try run(away.path); try #require(one > 1 && other > 1); defer { kill(other, SIGKILL); kill(one, SIGKILL) }
        let g = AddOnGuide(c.id, w), task = Task { await g.untilStopped() }; #expect(await until { g.programs?.count == 1 }); let p = try #require(g.programs?.first)
        #expect(p.name == "sleep" && p.kind == .runs && p.all.map(\.id.pid) == [one] && p.app.isEmpty)
        g.quitAll(); #expect(await task.value); #expect(kill(one, 0) != 0 && kill(other, 0) == 0 && g.item?.programs == 1 && g.item?.stopped != nil && g.programs?.isEmpty == true)
        // A number that belongs to another program now is left alone.
        AddOnPrograms.quit(AddOnProgram(id: "z", name: "z", kind: .runs, all: [.init(id: ProcID(pid: other, start: 1), path: "/bin/sleep")], since: now), hard: true); try await Task.sleep(for: .milliseconds(100)); #expect(kill(other, 0) == 0)
    }

    @Test func removingItAndPuttingItBack() async throws {
        let h = Home(), s = Shop(), w = await start(h, s), id = try #require(w.memory.openCases.first?.id), moved = "\(h.path)/shop/node_modules", g = AddOnGuide(id, w); #expect(g.item?.state == .bad)
        // The folder is not in the real home folder, so Pulse refuses it and changes nothing.
        g.trash(); #expect(await until { !g.moving }); #expect(g.refused && Folder.exists(moved) && g.item?.gone == nil); #expect(await !g.isGone() && g.stillHere)
        // The user takes it away. Pulse sees that.
        let watching = Task { await g.untilGone() }; defer { watching.cancel() }; try await Task.sleep(for: .milliseconds(300)); h.remove("shop/node_modules"); #expect(await until(12) { g.item?.gone != nil }); #expect(g.item?.state == .keys && !g.refused && !g.stillHere)
        // It comes back by itself: that is said, and the keys count again.
        g.changed("npm", true); #expect(g.item?.state == .fine); h.package("shop", "tint-shelf", "2.1.4"); await w.recheck(); #expect(g.item?.state == .bad && g.item?.again != nil && g.item?.changed == [])
        // The safe version takes its place.
        h.remove("shop/node_modules"); h.package("shop", "tint-shelf", "2.1.3"); await w.recheck(); let last = try #require(g.item); #expect(last.gone != nil && AddOnPlan.here(last, g.memory) == "2.1.3")
    }

    /// Practice does all of it, and nothing on the Mac or in Pulse's memory changes.
    @Test func practice() async throws {
        let g = AddOnGuide(practice: Date()), c = try #require(g.item); #expect(g.isPractice && c.state == .bad && AddOnPlan.make(c).trash == ["/pretend/shop-website/node_modules"] && !Folder.exists("/pretend"))
        let t = Task { await g.untilStopped() }; #expect(await until { g.programs?.count == 3 }); #expect(g.programs!.allSatisfy { $0.all.isEmpty }); g.quitAll(); #expect(await t.value); #expect(g.item?.programs == 3)
        #expect(await !g.isGone()); g.trash(); #expect(await until { g.item?.gone != nil }); g.putBack(); #expect(g.item?.gone == nil); g.trash(); #expect(await until { g.item?.gone != nil && !g.moving }); #expect(await g.isGone())
        g.pretendInstall(); #expect(await until { g.installed }); let last = try #require(g.item); #expect(AddOnPlan.here(last, g.memory) == "2.1.3")
        for k in c.keys { g.changed(k.id, true) }; #expect(g.item?.state == .fine && g.item?.opensAt == 4)
    }
}

@Suite("Add-ons guide: the words") @MainActor struct AddOnGuideWordTests {
    private func full(_ k: String) -> (m: AddOnMemory, r: AddOnReading, looks: Bool) { let (m, _, l) = AddOnSamples.memory(k); return (m, AddOnReading(m, looks: l, now: now), l) }

    @Test func theCardInTheMenu() {
        var m = AddOnSamples.memory(many: true); func card(_ looks: Bool = true) -> String? { AddOnTourText.card(m, looks: looks, now: now)?.text }
        #expect(card() == "4,386 code packages, extensions and AI tools. None is known to be bad." && card(false) == "4,386 code packages, extensions and AI tools.")
        m.invited = now; #expect(card() == nil); m.invited = nil; m.toured = now; #expect(card() == nil); m.toured = nil; let b = AddOnSamples.bad(); m.cases[b.id] = b; #expect(card() == nil, "something needs a look first")
        var none = AddOnMemory(); #expect(AddOnTourText.card(none, looks: true, now: now) == nil); none.since = now; #expect(AddOnTourText.card(none, looks: true, now: now) == nil)
        var r = HomeReading(); r.checkedAt = Date(); r.network.state = .normal; r.network.verdict = .safe; r.addOns = .init(text: "x"); #expect(r.showsAddOns && !r.showsMore); r.more = 2; #expect(!r.showsAddOns && r.showsMore); r.more = nil; r.update = .ready; #expect(!r.showsAddOns)
    }
    /// The card and the tour come one time, also after a restart.
    @Test func onlyOnce() async throws {
        let h = Home(), f = AddOnFile(url: URL(fileURLWithPath: h.path + "/m.json")), w = AddOnWatch(settings: nil, file: f, list: nil, packs: h.packs); h.package("p", "leaf", "1.0.0"); await w.look(walk: true); #expect(AddOnTourText.card(w.memory, looks: false, now: Date()) != nil)
        w.toured(); #expect(w.memory.toured != nil && w.memory.invited != nil && AddOnTourText.card(w.memory, looks: false, now: Date()) == nil); try await Task.sleep(for: .milliseconds(300)); #expect(f.read().toured != nil)
    }
    @Test func theLiveStrip() {
        let (m, r, _) = full("many"); func strip(_ m: AddOnMemory, _ r: AddOnReading, looks: Bool = true, ai: Bool = true) -> [AddOnLive] { AddOnLive.make(r, m, looks: looks, ai: ai, checked: now.addingTimeInterval(-120), now: now) }
        let s = strip(m, r); #expect(s.map(\.title) == ["244,464 on the list", "4,249 of your add-ons", "23 AI tools and skills"] && s.map(\.text) == ["New list today, 2:00 PM", "None is on it, 2 min ago", "None changed this week"] && s.allSatisfy { $0.mark == .ok })
        let b = full("badlist"), t = strip(b.m, b.r); #expect(t[1].mark == .bad && t[1].text.hasPrefix("1 is on it") && t[2].mark == .warm); let o = strip(m, r, looks: false, ai: false); #expect(o.allSatisfy { $0.text == "Off in Settings" } && o.allSatisfy { $0.mark != .ok })
    }
    @Test func oneQuestion() {
        let m = full("ask").m, a = m.here.first { $0.name == "Mail Helper" && $0.usedBy == "Claude" }!, q = AddOnAsk.make(a, a.changes[0], m, now: now); #expect(q.title == "Mail Helper goes somewhere new. Did you change this?" && q.subtitle == "An AI tool in Claude and Cursor" && q.choices.map(\.label) == ["I changed it", "Help me decide", "Turn it off"])
        func first(_ n: AddOnAge?, _ o: AddOnAge? = nil) -> AddOnClue { AddOnClue.make(a, a.changes[0], new: n, old: o)[0] }
        #expect(first(nil).waits && first(.asking).waits && !first(.unknown).waits); #expect(first(.days(6), .days(1500)).title == "The new address is 6 days old" && first(.days(6), .days(1500)).text.hasPrefix("The old one has been around for 4 years.") && first(.days(6)).word == "A bad sign" && first(.days(400)).word == "A good sign" && first(.days(120)).word == "Says little" && first(.days(0)).title == "The new address is from today")
        let off = AddOnOff.make(a, m, home: "/h", apps: { _ in nil }); #expect(off.map(\.title) == ["Turn it off in Claude", "Turn it off in Cursor"]); let half = full("turnoffhalf").m; #expect(AddOnOff.make(half.addOns.values.first { $0.name == "Mail Helper" }!, half, home: "/h").map(\.isOff) == [true, false])
    }

    /// Every step in every state: full sentences, no dashes, no leftovers.
    @Test func plainWordsEverywhere() {
        func odd(_ w: String) -> Bool { ["\u{2014}", "nil", "..", ".\u{201D}.", "  ", "Optional", "\t", "\u{201C}\u{201D}"].contains { w.contains($0) } }
        func check(_ words: [String], _ at: String) { let wrong = words.filter { odd($0) }; #expect(wrong.isEmpty, "\(at): \(wrong)") }
        let programs = [AddOnProgram(id: "1", name: "Claude", kind: .works, since: now), AddOnProgram(id: "2", name: "Terminal", kind: .window, since: now), AddOnProgram(id: "3", name: "Node", kind: .runs, since: now), AddOnProgram(id: "4", name: "Cursor", kind: .open, since: now)]
        for k in ["fix1", "fix3", "fixagain", "fixtrash", "fixtrashed", "fix4", "fixleft", "fixdone", "fixeditor", "fixhere", "maybe"] {
            let (m, _, _) = AddOnSamples.memory(k); for c in m.cases.values { for run in [nil, [], Array(programs.prefix(1)), programs] { for n in 0...4 {
                let s = AddOnStepText.make(n, c, programs: run, now: now); check([s.title, s.text, s.note, s.pill.text, AddOnStepText.subtitle(c)] + s.plates.flatMap { [$0.name, $0.word] }, "\(k) \(n)"); #expect(s.plates.count == 3 && !s.title.isEmpty && !s.pill.icon.isEmpty)
            } }
            for p in programs { check([AddOnStepText.uses(p, c, now: now)], k) }
            for r in [false, true] { for h in [false, true] { for p in AddOnStepText.remove(c, m, refused: r, stillHere: h, now: now) { check([p.title, p.text] + p.buttons.map(\.label), k) } } }
            for x in c.keys { check(AddOnStepText.how(x), x.id); #expect(AddOnStepText.how(x).count == 3) }; check(AddOnStepText.done(c, m, now: now).flatMap { [$0.title, $0.text] } + [AddOnStepText.letter(c), AddOnStepText.accounts(c)?.text ?? ""], k) }
        }
        for id in ["github", "ssh", "npm", "pypi", "aws", "google", "docker", "kube", "claude", "chatgpt", "gemini", "env|shop"] { let h = AddOnStepText.how(RiskKey(id: id, path: "/h/.pypirc")); #expect(h.count == 3); check(h, id) }
        for k in ["tour1", "tournolist", "touroff", "tourfirst", "tool", "brew"] { let (m, r, l) = full(k); for n in 0..<4 { for small in [false, true] { for ai in [false, true] { let t = AddOnTourText.make(n, r, m, looks: l, ai: ai, small: small); check([t.title, t.text, t.note ?? ""] + t.points.flatMap { [$0.title, $0.text] }, "\(k) \(n)") } } } }
        for k in ["ask", "decideskill", "decidestart", "decideprogram", "turnoffhalf", "turnoffskill"] {
            let (m, id, _) = AddOnSamples.memory(k), a = m.addOns[String(id!.dropFirst(4))]!, c = a.changes[0], q = AddOnAsk.make(a, c, m, now: now); check([q.title, q.subtitle, q.text, q.before ?? "", q.now ?? "", q.since] + q.choices.flatMap { [$0.title, $0.text, $0.label] }, k)
            for age in [AddOnAge.asking, .unknown, .days(0), .days(1), .days(40), .days(200), .days(3000)] { let clues = AddOnClue.make(a, c, new: age, old: age); #expect(clues.count == 3); check(clues.flatMap { [$0.title, $0.text, $0.word, $0.label] }, k) }
            check(AddOnClue.stake(a, q.names).flatMap { [$0.title, $0.text] } + AddOnOff.make(a, m, home: "/h").flatMap { [$0.title, $0.text] }, k)
        }
    }
}

/// The list that MojoVerify really gives out, into a folder that is thrown away: `PULSE_BADLIST=1 swift test --filter BadListLiveCheck`
@Suite(.enabled(if: ProcessInfo.processInfo.environment["PULSE_BADLIST"] != nil)) struct BadListLiveCheck {
    @Test func theRealList() async throws {
        let h = Home(), store = BadListStore(folder: URL(fileURLWithPath: h.path + "/bad-list")), t = Date(); #expect(try await store.refresh()); let (i, files) = try #require(store.current()), t1 = Date()
        print("LIVE list", i.entries, "entries,", i.parts.count, "parts,", i.parts.map(\.bytes), "bytes, made", i.made, "in", t1.timeIntervalSince(t), "s"); #expect(i.entries > 200_000 && Date().timeIntervalSince(i.made) < 2 * 86400)
        let names = ["npm\tflatmap-stream", "npm\tchalk", "npm\tdebug", "npm\treact", "npm\tfs"], f = BadList.find(Set(names), in: files)!; print("LIVE find in", Date().timeIntervalSince(t1), "s:", f.mapValues(\.versions))
        #expect(f["npm\tflatmap-stream"]?.means("0.1.1") == true && f["npm\tchalk"]?.has("5.6.1") == true && f["npm\tchalk"]?.has("5.6.0") == false && f["npm\tdebug"]?.has("4.4.2") == true && f["npm\treact"] == nil && f["npm\tfs"]?.means("0.0.1-security") != true)
        #expect(try await !store.refresh(), "nothing new, so nothing is downloaded again")
        var lines = 0, wrong = 0, kinds: [String: Int] = [:]; for u in files { for l in try String(contentsOf: u, encoding: .utf8).split(separator: "\n") { lines += 1; if l.hasPrefix("-") { continue }; if let e = BadEntry(line: l) { kinds[e.kind, default: 0] += 1 } else { wrong += 1 } } }; print("LIVE lines", lines, "not readable", wrong, kinds); #expect(wrong == 0)
    }
}
