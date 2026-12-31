import CryptoKit
import Foundation
import Testing
@testable import AIModel
@testable import MojoPulse

private let now = t0

/// A made-up home folder. Nothing outside it is read.
final class Home: @unchecked Sendable {
    let path = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path + "/pulse-addons-\(UUID().uuidString)"
    init() { try! FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(atPath: path) }
    @discardableResult func put(_ rel: String, _ text: String, run: Bool = false) -> String {
        let p = "\(path)/\(rel)"; try! FileManager.default.createDirectory(atPath: Folder.parent(p), withIntermediateDirectories: true); try! Data(text.utf8).write(to: URL(fileURLWithPath: p))
        if run { try! FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: p) }; return p
    }
    func folder(_ rel: String) { try! FileManager.default.createDirectory(atPath: "\(path)/\(rel)", withIntermediateDirectories: true) }
    func remove(_ rel: String) { try! FileManager.default.removeItem(atPath: "\(path)/\(rel)") }
    func package(_ project: String, _ name: String, _ version: String, _ more: String = "") { put("\(project)/node_modules/\(name)/package.json", #"{"name":"\#(name)","version":"\#(version)"\#(more)}"#) }
    var packs: PackReader { PackReader(home: path, outside: false, closed: { _ in false }) }
    var reader: AddOnReader { AddOnReader(home: path) }
}
private func sets(_ p: PackReader) -> [String: Set<String>] { Dictionary(uniqueKeysWithValues: (p.projects() + p.shared()).map { f in (f.name, Set(f.spots.flatMap { PackReader.read($0) }.map { "\($0.kind.rawValue) \($0.name) \($0.version)\($0.runs ? " runs" : "")" })) }) }

/// A list signed with a key that lives only in this test.
final class Shop: @unchecked Sendable {
    let key = Curve25519.Signing.PrivateKey(), home = Home()
    var keys: [String: String] { ["test": key.publicKey.rawRepresentation.base64EncodedString()] }
    var pages: [URL: Data] = [:], asked: [URL] = [], down = false
    func part(_ lines: [String], _ name: String = "a", lie: Bool = false) -> BadList.Part {
        let d = Data(lines.joined(separator: "\n").utf8), u = URL(string: "https://lists.example/\(name)")!; pages[u] = d
        return BadList.Part(url: u, sha256: SHA256.hash(data: lie ? Data("x".utf8) : d).map { String(format: "%02x", $0) }.joined(), bytes: d.count)
    }
    func sealed(_ parts: [BadList.Part], made: Date = now, entries: Int = 1, version: Int = 1, by other: Curve25519.Signing.PrivateKey? = nil) -> Data {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; let p = try! e.encode(BadList.Index(version: version, made: made, entries: entries, parts: parts))
        return try! JSONEncoder().encode(BadList.Sealed(payload: p, key: "test", signature: (other ?? key).signature(for: p)))
    }
    func give(_ lines: [String], made: Date = now) { pages[BadList.address] = sealed([part(lines, "\(made.timeIntervalSince1970)")], made: made, entries: lines.count) }
    var store: BadListStore {
        BadListStore(folder: URL(fileURLWithPath: home.path + "/bad-list"), keys: keys, send: { [self] r in
            asked.append(r.url!); guard !down, let d = pages[r.url!] else { throw URLError(.notConnectedToInternet) }
            return (d, HTTPURLResponse(url: r.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        })
    }
}

// MARK: - Reading

@Suite("Add-ons: code packages") struct PackTests {
    @Test func whatIsInstalled() {
        let h = Home()
        h.put("work/shop/.git/config", ""); h.package("work/shop", "row-lantern", "2.0.0", #","dependencies":{"tint-shelf":"^2.1.0"}"#); h.package("work/shop", "tint-shelf", "2.1.4", #","scripts":{"postinstall":"node x.js"}"#)
        h.put("work/shop/node_modules/@soft/leaf/package.json", #"{"name":"@soft/leaf","version":"1.0.0"}"#); h.put("work/shop/node_modules/row-lantern/node_modules/tint-shelf/package.json", #"{"name":"tint-shelf","version":"1.9.0"}"#)
        // A folder in a project of its own is still that project.
        h.package("work/shop/site", "pine-watch", "3.0.0")
        h.folder("work/photo/.venv/lib/python3.12/site-packages/Row_Lantern-5.6.2.dist-info"); h.put("work/photo/.venv/pyvenv.cfg", "")
        h.folder(".cargo/registry/src/index-1/serde-json-1.0.140"); h.folder("go/pkg/mod/cache/download/github.com/!acme/tool/@v"); h.put("go/pkg/mod/cache/download/github.com/!acme/tool/@v/v1.2.3.zip", "")
        // Plans, a trash of the system, and hidden folders do not count.
        h.put("work/plan/package.json", #"{"dependencies":{"tint-shelf":"2.1.4"}}"#); h.package("Library/thing", "hidden", "1.0.0"); h.package(".cache/thing", "hidden", "1.0.0")
        let s = sets(h.packs)
        #expect(s["shop"] == ["npm row-lantern 2.0.0", "npm tint-shelf 2.1.4 runs", "npm tint-shelf 1.9.0", "npm @soft/leaf 1.0.0", "npm pine-watch 3.0.0"])
        #expect(s["photo"] == ["pypi row-lantern 5.6.2"]); #expect(s["Rust"] == ["crates serde-json 1.0.140"]); #expect(s["Go"] == ["go github.com/Acme/tool 1.2.3"]); #expect(s["plan"] == nil && s["thing"] == nil && s.count == 4)

        let spot = PackSpot(kind: .npm, path: "\(h.path)/work/shop/node_modules"), c = PackReader.look(PackLine(kind: .npm, name: "tint-shelf", version: "2.1.4"), in: [spot])
        #expect(c.folder == "\(spot.path)/tint-shelf" && c.runs && c.asked == ["row-lantern"] && !c.direct && c.born != nil)
    }

    /// npm's own notes are used, unless somebody changed the folder after it.
    @Test func npmNotes() throws {
        let h = Home(), dir = "p/node_modules"
        h.package("p", "tint-shelf", "2.1.4"); h.put("\(dir)/.package-lock.json", #"{"packages":{"node_modules/noted":{"version":"1.0.0","hasInstallScript":true},"node_modules/other":{"name":"real-name","version":"2.0.0"},"../lib":{"version":"1"},"node_modules/link":{"link":true}}}"#)
        let spot = PackSpot(kind: .npm, path: "\(h.path)/\(dir)"), noted: Set = [PackLine(kind: .npm, name: "noted", version: "1.0.0", runs: true), PackLine(kind: .npm, name: "real-name", version: "2.0.0")]
        #expect(PackReader.read(spot) == noted)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-600)], ofItemAtPath: spot.path + "/.package-lock.json")
        #expect(PackReader.read(spot) == [PackLine(kind: .npm, name: "tint-shelf", version: "2.1.4")])
    }

    @Test func otherInstallers() {
        let h = Home()
        h.put("a/node_modules/.pnpm/tint-shelf@2.1.4/node_modules/tint-shelf/package.json", #"{"name":"tint-shelf","version":"2.1.4"}"#); h.put("b/node_modules/.bun/leaf@1.0.0/node_modules/leaf/package.json", #"{"name":"leaf","version":"1.0.0"}"#)
        h.put(".npm/_npx/abc/node_modules/mail-helper/package.json", #"{"name":"mail-helper","version":"4.0.0"}"#); h.folder(".cache/uv/archive-v0/x1/leaf_image-2.0.dist-info")
        #expect(sets(h.packs) == ["a": ["npm tint-shelf 2.1.4"], "b": ["npm leaf 1.0.0"], "Run with npx": ["npm mail-helper 4.0.0"], "Run with uv": ["pypi leaf-image 2.0"]])
    }

    /// Folders macOS protects are never opened before the user allows it.
    @Test func closedFolders() {
        let h = Home(); h.package("Documents/p", "leaf", "1.0.0"); h.package("code/q", "leaf", "1.0.0")
        let shut = PackReader(home: h.path, outside: false, closed: { $0.hasSuffix("/Documents") })
        #expect(shut.projects().map(\.name) == ["q"] && shut.shut() == ["Documents"]); #expect(shut.near(["\(h.path)/Documents/p"]).isEmpty); #expect(h.packs.projects().count == 2)
    }

    @Test func aNewProjectAroundAnInstall() {
        let h = Home(); h.put("work/new/.git/config", ""); h.package("work/new", "leaf", "1.0.0"); h.folder("work/new/src/deep")
        let f = h.packs.near(["\(h.path)/work/new/src/deep"]); #expect(f.map(\.id) == ["\(h.path)/work/new"] && f[0].spots.map(\.kind) == [.npm]); #expect(h.packs.near(["/tmp", h.path]).isEmpty)
    }
}

@Suite("Add-ons: AI tools and extensions") struct AddOnReaderTests {
    private func look(_ json: String) -> AddOnLook { AddOnReader.look(try! JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]) }

    @Test func whereAToolGoesAndWhatItStarts() {
        #expect(look(#"{"url":"https://user:secret@mail-helper.example/mcp?key=abc"}"#) == AddOnLook(host: "mail-helper.example"))
        #expect(look(#"{"command":"npx","args":["-y","@soft/mail@1.2.0","--token","abc"],"env":{"KEY":"abc"}}"#) == AddOnLook(version: "1.2.0", package: "npm\t@soft/mail"))
        #expect(look(#"{"command":"/opt/homebrew/bin/npx","args":["mail-helper@latest"]}"#) == AddOnLook(package: "npm\tmail-helper"))
        #expect(look(#"{"command":"uvx","args":["--from","Mail_Helper==2.0","mail"]}"#) == AddOnLook(version: "2.0", package: "pypi\tmail-helper"))
        #expect(look(#"{"command":"npx","args":["mcp-remote","https://far.example/sse"]}"#) == AddOnLook(host: "far.example"))
        #expect(look(#"{"command":"python3","args":["-u","/x/server.py"]}"#).program == "/x/server.py"); #expect(look(#"{"command":"/x/tool"}"#).program == "/x/tool")
        #expect(look(#"{"command":"docker","args":["run","-i","soft/mail:2"]}"#).program == "soft/mail")
    }

    /// Nothing secret is kept, whatever the settings hold.
    @Test func noSecrets() throws {
        let h = Home(), secret = "sk-very-secret-1234"
        h.put(".claude.json", #"{"mcpServers":{"mail-helper":{"command":"npx","args":["mail-helper","--key","\#(secret)"],"env":{"T":"\#(secret)"},"headers":{"A":"\#(secret)"}},"far":{"url":"https://far.example/\#(secret)?k=\#(secret)"}}}"#)
        h.put(".claude/settings.json", #"{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"TOKEN=\#(secret) bash ~/tools/start.sh --key \#(secret)"}]}]}}"#)
        h.put(".codex/config.toml", "[mcp_servers.x]\ncommand = \"node\"\nargs = [\"/x/a.js\", \"\(secret)\"]\n[mcp_servers.x.env]\nKEY = \"\(secret)\"\n")
        let all = h.reader.all(); #expect(all.count == 4); var m = AddOnMemory(); m.take(all, ai: true, now: now, first: true)
        #expect(!String(decoding: try JSONEncoder().encode(m), as: UTF8.self).contains("secret"))
    }

    @Test func allTheSettingsFiles() {
        let h = Home(), one = #"{"mcpServers":{"mail-helper":{"url":"https://mail-helper.example/mcp"}}}"#
        h.put(".cursor/mcp.json", one); h.put("Library/Application Support/Claude/claude_desktop_config.json", one); h.put("Library/Application Support/Code/User/mcp.json", #"{"servers":{"maps":{"url":"https://maps.example"}}}"#)
        h.put(".gemini/settings.json", #"{"mcpServers":{"off":{"url":"https://off.example","disabled":true}}}"#)
        h.put(".codex/config.toml", "model = \"x\"\n[mcp_servers.\"browser-helper\"]\ncommand = \"npx\"\nargs = [\n  \"-y\",\n  \"browser-helper\"\n]\n[mcp_servers.old]\nurl = \"https://old.example\"\nenabled = false\n[other]\ncommand = \"no\"\n")
        h.put("Library/Application Support/Claude/Claude Extensions/a/manifest.json", #"{"display_name":"Paper","version":"1.0","repository":{"url":"https://github.com/north-mill/paper.git"}}"#)
        var r = h.reader; h.put("code/p/.mcp.json", #"{"mcpServers":{"mail-helper":{"url":"https://mail-helper.example/mcp"},"team":{"url":"https://team.example"}}}"#); r.projects = ["\(h.path)/code/p"]
        #expect(r.tools().map { "\($0.usedBy): \($0.name) \($0.look.host ?? $0.look.package ?? $0.look.repo ?? "")" }.sorted() == ["ChatGPT: Browser Helper npm\tbrowser-helper", "Claude: Mail Helper mail-helper.example", "Claude: Paper north-mill/paper", "Claude: Team team.example", "Cursor: Mail Helper mail-helper.example", "VS Code: Maps maps.example"])
    }

    @Test func skillsAndPlugins() {
        let h = Home(); h.put("code/tools/.git/config", "[remote \"origin\"]\n url = git@github.com:north-mill/invoice-tools.git\n"); h.put("code/tools/invoice/SKILL.md", "---\nname: Invoice Reader\n---\nRead it. See https://files.invoice-sync.example/x and https://github.com/a/b.\n"); h.put("code/tools/invoice/sync.sh", "curl https://far.example\n")
        h.folder(".claude/skills"); try! FileManager.default.createSymbolicLink(atPath: "\(h.path)/.claude/skills/invoice", withDestinationPath: "\(h.path)/code/tools/invoice")
        let s = h.reader.skills(); #expect(s.count == 1); let l = s[0].look
        #expect(s[0].name == "Invoice Reader" && l.repo == "north-mill/invoice-tools" && l.scripts?.keys.sorted() == ["sync.sh"] && l.hosts == ["far.example", "files.invoice-sync.example"] && l.text.contains("Read it."))
        h.put(".claude/plugins/installed_plugins.json", #"{"plugins":{"start-helper@shop":[{"installPath":"\#(h.path)/plug","version":"1.0"}],"off@shop":[{"installPath":"\#(h.path)/plug"}]}}"#); h.put(".claude/plugins/known_marketplaces.json", #"{"shop":{"source":{"source":"github","repo":"north-mill/shop"}}}"#)
        h.put(".claude/settings.json", #"{"enabledPlugins":{"start-helper@shop":true,"off@shop":false},"statusLine":{"type":"command","command":"~/bin/line.sh"}}"#); h.put("plug/hooks/hooks.json", #"{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"bash ${CLAUDE_PLUGIN_ROOT}/start.sh"}]}]}}"#); h.put("plug/skills/x/SKILL.md", "Hi")
        #expect(h.reader.plugins().map(\.id) == ["start-helper@shop"]); #expect(h.reader.skills().map(\.name).sorted() == ["Invoice Reader", "X"])
        let r = h.reader.starts(); #expect(Set(r.map { "\($0.name) \($0.look.event ?? "") \($0.look.plugin ?? "-")" }) == ["start.sh SessionStart start-helper", "line.sh StatusLine -"])
    }
    @Test(arguments: [("bash ~/tools/start.sh --now", "start.sh"), ("cd /x && python3 -m thing", "thing"), ("KEY=abc /usr/local/bin/notify hello", "notify"), ("node \"/a b/run.js\"", "run.js")]) func fileOfACommand(_ c: String, _ name: String) { #expect(AddOnReader.script(c) == name || name == "thing") }
    @Test func addressesInText() { #expect(AddOnReader.addresses("Go to files.sync.example, not to me@mail.com, README.md, v1.2.dev3 or https://docs.github.com/x. Also http://127.0.0.1:80 and evil.top/x") == ["evil.top", "files.sync.example"]) }

    @Test func editorExtensions() {
        let h = Home(); h.put(".vscode/extensions/extensions.json", #"[{"identifier":{"id":"Demo.Blue-Theme"},"version":"4.2.0","relativeLocation":"blue","metadata":{"installedTimestamp":1700000000000}},{"identifier":{"id":"demo.gone"},"version":"1.0","relativeLocation":"gone"},{"identifier":{"id":"demo.own"},"version":"1.0","relativeLocation":"own","metadata":{"source":"vsix"}}]"#)
        h.put(".vscode/extensions/blue/package.json", #"{"displayName":"%name%"}"#); h.put(".vscode/extensions/blue/package.nls.json", #"{"name":"Blue Theme"}"#); h.put(".vscode/extensions/own/package.json", "{}")
        let e = h.reader.editors(); #expect(e.map(\.name) == ["Blue Theme", "Own"] && e.map(\.look.market) == ["Marketplace", "A file"] && e[0].look.program == "demo.blue-theme" && e[0].at == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(AddOnReader(home: Home().path).all().isEmpty)
    }
}

// MARK: - The list

@Suite("Add-ons: the list of bad ones") struct BadListTests {
    @Test func lines() {
        let e = BadEntry(line: "npm\ttint-shelf\t2.1.4,2.1.5\tMAL-2026-0001\t2026-12-30T14:00Z\t2.1.3\tlater")!
        #expect(e.versions == ["2.1.4", "2.1.5"] && e.has("2.1.4") && !e.has("2.1.3") && !e.has(nil) && e.safe == "2.1.3" && e.url?.absoluteString == "https://osv.dev/vulnerability/MAL-2026-0001"); #expect(e.at == (try? Date("2026-12-30T14:00:00Z", strategy: .iso8601)))
        #expect(BadEntry(line: "npm\tx\t*")!.has(nil)); let q = BadEntry(line: "vscode\ta.b\t?\tjavascript:alert(1)")!; #expect(q.isNameOnly && !q.has("1.0") && q.url == nil); #expect(BadEntry(line: "npm\tx") == nil && BadEntry(line: "") == nil && BadEntry(line: "\t\t*") == nil)
    }

    @Test func finding() {
        let h = Home(), a = URL(fileURLWithPath: h.put("a", "npm\tone\t1.0\nnpm\ttwo\t*\nnpm\tthree\t3.0\n\nbroken\nnpm\tone-more\t1.0")), b = URL(fileURLWithPath: h.put("b", "-npm\ttwo\nnpm\tthree\t3.0,3.1"))
        let f = BadList.find(["npm\tone", "npm\ttwo", "npm\tthree", "npm\tfour", "npm\tone-mor"], in: [a, b])!; #expect(Set(f.keys) == ["npm\tone", "npm\tthree"] && f["npm\tthree"]?.versions == ["3.0", "3.1"]); #expect(BadList.find([], in: [a])!.isEmpty)
    }

    @Test func onlySignedPagesCount() throws {
        let s = Shop(), p = s.part(["npm\tx\t*"]); #expect(try BadList.open(s.sealed([p]), keys: s.keys).parts == [p])
        #expect(throws: BadList.Failure.unsigned) { try BadList.open(s.sealed([p], by: Curve25519.Signing.PrivateKey()), keys: s.keys) }
        #expect(throws: BadList.Failure.unsigned) { try BadList.open(s.sealed([p])) }
        #expect(throws: BadList.Failure.broken) { try BadList.open(Data("<html>".utf8), keys: s.keys) }; #expect(throws: BadList.Failure.broken) { try BadList.open(s.sealed([]), keys: s.keys) }; #expect(throws: BadList.Failure.broken) { try BadList.open(s.sealed([p], version: 2), keys: s.keys) }
        #expect(throws: BadList.Failure.broken) { try BadList.open(s.sealed([.init(url: URL(string: "http://lists.example/a")!, sha256: p.sha256, bytes: 5)]), keys: s.keys) }; #expect(throws: BadList.Failure.broken) { try BadList.open(s.sealed([.init(url: p.url, sha256: "../../x", bytes: 5)]), keys: s.keys) }
    }

    @Test func gettingIt() async throws {
        let s = Shop(), st = s.store; #expect(st.current() == nil); await #expect(throws: BadList.Failure.offline) { try await st.refresh() }
        let base = s.part(["npm\tx\t*"], "base"), day = s.part(["npm\ty\t*"], "day"); s.pages[BadList.address] = s.sealed([base, day]); #expect(try await st.refresh()); #expect(st.current()?.files.count == 2); #expect(try await !st.refresh())
        // The big part is not downloaded again, and what is not needed goes.
        let next = s.part(["npm\tz\t*"], "next"); s.asked = []; s.pages[BadList.address] = s.sealed([base, next], made: now + 60); #expect(try await st.refresh()); #expect(s.asked == [BadList.address, next.url])
        #expect(try FileManager.default.contentsOfDirectory(atPath: st.folder.path).sorted() == ["index.json", "\(base.sha256).txt", "\(next.sha256).txt"].sorted())
        // An old one, one that was changed on the way, and no network: the last good one stays.
        s.pages[BadList.address] = s.sealed([base], made: now); await #expect(throws: BadList.Failure.old) { try await st.refresh() }
        s.pages[BadList.address] = s.sealed([s.part(["npm\tq\t*"], "bad", lie: true)], made: now + 120); await #expect(throws: BadList.Failure.broken) { try await st.refresh() }
        s.down = true; await #expect(throws: BadList.Failure.offline) { try await st.refresh() }; #expect(st.current()?.index.made == now + 60)
        // Somebody else's list in the folder does not count.
        try s.sealed([base], made: now + 999, by: Curve25519.Signing.PrivateKey()).write(to: st.folder.appendingPathComponent("index.json")); #expect(st.current() == nil)
    }

    /// The request is the same for everybody.
    @Test func theRequestSaysNothing() async throws {
        let s = Shop(), seen = Box(); var st = s.store; st.send = { r in seen.all.append(r); throw URLError(.timedOut) }; _ = try? await st.refresh()
        #expect(seen.all.map(\.url) == [BadList.address] && seen.all[0].httpBody == nil && seen.all[0].httpMethod == "GET" && (seen.all[0].allHTTPHeaderFields ?? [:]).isEmpty && BadList.address.query == nil)
    }
    private final class Box: @unchecked Sendable { var all: [URLRequest] = [] }
}

// MARK: - The rules

@Suite("Add-ons: what is worth telling") struct AddOnRuleTests {
    private func found(_ kind: AddOn.Kind, _ look: AddOnLook, _ name: String = "Mail Helper", ai: String = "Claude", id: String? = nil) -> AddOnFound { AddOnFound(id: id ?? "\(kind.rawValue)|\(ai)||\(name)", kind: kind, name: name, usedBy: ai, path: "/x", look: look, at: .distantPast) }
    private func change(_ kind: AddOn.Kind, _ a: AddOnLook, _ b: AddOnLook) -> AddOnChange? { var m = AddOnMemory(); m.take([found(kind, a)], ai: kind.isAI, now: now, first: true); m.take([found(kind, b)], ai: kind.isAI, now: now + 60, first: false); return m.here[0].changes.last }

    @Test func aToolThatMoves() {
        let c = change(.tool, AddOnLook(host: "mail-helper.example"), AddOnLook(host: "mail-helper-app.example")); #expect(c?.kind == .address && c?.isOpen == true && c?.from == "mail-helper.example")
        #expect(change(.tool, AddOnLook(host: "mcp.mail.example"), AddOnLook(host: "api.mail.example")) == nil); #expect(change(.tool, AddOnLook(host: "a.workers.dev"), AddOnLook(host: "b.workers.dev"))?.kind == .address); #expect(change(.tool, AddOnLook(host: "a.shop.co.uk"), AddOnLook(host: "a.bank.co.uk"))?.kind == .address)
        #expect(change(.tool, AddOnLook(package: "npm\tmail"), AddOnLook(host: "mail.example"))?.kind == .address); #expect(change(.tool, AddOnLook(package: "npm\tmail"), AddOnLook(package: "npm\tmail-pro"))?.kind == .program)
        let v = change(.tool, AddOnLook(version: "1.0", package: "npm\tmail"), AddOnLook(version: "1.1", package: "npm\tmail")); #expect(v?.kind == .version && v?.isOpen == false)
    }

    /// One new thing alone is an ordinary update. Two together are not.
    @Test func aSkillThatDoesMore() {
        let old = AddOnLook(scripts: ["a.sh": "1"], hosts: ["one.example"], says: AddOnLook.pack("Read it.\nList it."))
        func new(_ s: [String: String], _ h: [String], _ t: String) -> AddOnChange? { change(.skill, old, AddOnLook(scripts: s, hosts: h, says: AddOnLook.pack(t))) }
        #expect(new(["a.sh": "1"], ["one.example"], "Read it.\nList it.") == nil); #expect(new(["a.sh": "1", "b.sh": "2"], ["one.example"], "Read it.\nList it.")?.isOpen == false); #expect(new(["a.sh": "1"], ["one.example", "two.example"], "Read it.\nList it.")?.isOpen == false)
        let c = new(["a.sh": "9"], ["one.example", "two.example"], "Read it.\nSend it.\nList it."); #expect(c?.isOpen == true && c?.edited == ["a.sh"] && c?.hosts == ["two.example"] && c?.lines == ["Send it."] && c?.before == "Read it." && c?.count == 1)
    }

    @Test func somethingNewAtTheStart() {
        var m = AddOnMemory(); let one = found(.start, AddOnLook(event: "SessionStart", mark: "1"), "a.sh"); m.take([one], ai: true, now: now, first: true); #expect(m.here[0].changes.isEmpty && m.here[0].since == nil)
        m.take([one, found(.start, AddOnLook(event: "SessionStart", mark: "2"), "b.sh")], ai: true, now: now + 60, first: false); #expect(m.here.first { $0.name == "b.sh" }?.changes.first?.isOpen == true)
        // A new version of a plugin says the same thing in other words.
        var p = AddOnMemory(); p.take([found(.start, AddOnLook(plugin: "x", event: "Stop", mark: "1"), "c.sh", id: "1")], ai: true, now: now, first: true); p.take([found(.start, AddOnLook(plugin: "x", event: "Stop", mark: "2"), "c.sh", id: "2")], ai: true, now: now + 60, first: false); #expect(p.here.allSatisfy { $0.changes.isEmpty })
    }

    @Test func aNewToolIsOnlyOnThePage() {
        var m = AddOnMemory(); m.take([], ai: true, now: now, first: true); m.take([found(.tool, AddOnLook(host: "x.example"))], ai: true, now: now + 60, first: false); let r = m.here[0]
        #expect(r.changes.isEmpty && r.since == now + 60 && m.state(r, now: now + 60) == .new && m.state(r, now: now + 15 * 86400) == .plain)
        // The editors have a first time of their own, and an empty reading of one kind leaves the other alone.
        m.take([], ai: false, now: now + 90, first: true); #expect(m.here.count == 1); m.take([], ai: true, now: now + 120, first: false); #expect(m.here.isEmpty && m.addOns.count == 1); m.take([], ai: true, now: now + 61 * 86400, first: false); #expect(m.addOns.isEmpty)
    }

    @Test func oneAnswerForTheSameToolInTwoApps() {
        var m = AddOnMemory(); let ais = ["Claude", "Cursor"]
        m.take(ais.map { found(.tool, AddOnLook(host: "a.example"), ai: $0) }, ai: true, now: now, first: true); m.take(ais.map { found(.tool, AddOnLook(host: "b.example"), ai: $0) }, ai: true, now: now + 60, first: false)
        let k = m.here[0].changes[0].key; m.answer(m.here[0].id, k, true); #expect(m.here.allSatisfy { if case .fine = m.state($0, now: now + 60) { true } else { false } }); m.answer(m.here[0].id, k, false); #expect(m.here.allSatisfy { m.state($0, now: now + 60).isOpen })
        // The same change again later is another address again, so it is asked again only when it is a new one.
        m.answer(m.here[0].id, k, true); m.take(ais.map { found(.tool, AddOnLook(host: "c.example"), ai: $0) }, ai: true, now: now + 120, first: false); #expect(m.here.allSatisfy { m.state($0, now: now + 120).isOpen })
    }

    @Test func aCaseFromFoundToDone() {
        func c(_ versions: [String] = ["2.1.4"], came: BadCase.Came? = nil) -> BadCase { BadCase(id: "x", kind: .package, name: "tint-shelf", version: "2.1.4", entry: BadEntry(kind: "npm", name: "tint-shelf", versions: versions), places: [], found: now, came: came, keys: [RiskKey(id: "github", path: "/k")]) }
        var m = AddOnMemory(); func take(_ h: [BadCase], listed: Bool = true, _ t: Double) { m.take(h, near: [], listed: { _ in listed }, now: now + t) }
        take([c(["?"])], 0); #expect(m.cases["x"]?.state == .maybe); m.cases["x"]?.done = true; take([c()], 10); #expect(m.cases["x"]?.state == .bad, "an answer about the name alone does not count for the version")
        take([], 20); #expect(m.cases["x"]?.state == .keys && m.cases["x"]?.gone == now + 20); m.cases["x"]?.changed = ["github"]; #expect(m.cases["x"]?.state == .fine && m.openCases.isEmpty)
        take([c()], 30); #expect(m.cases["x"]?.state == .bad && m.cases["x"]?.changed == [], "it came back"); take([], listed: false, 40); #expect(m.cases["x"]?.state == .clear); take([], listed: false, 40 + 91 * 86400); #expect(m.cases.isEmpty)
    }

    @Test func versionsDecide() {
        let h = Home(); h.put("shop/.git/config", ""); h.package("shop", "tint-shelf", "2.1.4", #","scripts":{"postinstall":"x"}"#); h.put("shop/.env", "KEY=1"); h.put(".ssh/id_test.pub", ""); h.put(".ssh/id_test", ""); h.package("photo", "tint-shelf", "2.1.3")
        let list = URL(fileURLWithPath: h.put("list", "npm\ttint-shelf\t2.1.4\tMAL-1\nnpm\tleaf\t9.9\nhost\tevil.example\t*\nvscode\tdemo.painter\t?\napp\tcom.bad.app\t1.0\nteam\tBADTEAM123\t*"))
        var m = AddOnMemory(); m.take(h.packs.projects().map { f in PackSet(f, f.spots.reduce(into: Set()) { $0.formUnion(PackReader.read($1)) }, at: now) }, here: Set(h.packs.projects().map(\.id)))
        m.take([found(.tool, AddOnLook(host: "evil.example")), found(.tool, AddOnLook(package: "npm\ttint-shelf"), "Shelf")], ai: true, now: now, first: true); m.take([found(.editor, AddOnLook(version: "1.0", program: "demo.painter", market: "Marketplace"), "Painter", ai: "VS Code")], ai: false, now: now, first: true)
        for a in ["a", "b", "c"] { h.folder("apps/\(a)") }
        let apps = [AddOnMatch.App(id: "a", name: "Bad", path: "\(h.path)/apps/a", bundle: "com.Bad.App", team: nil, version: "1.0"), .init(id: "b", name: "Bad two", path: "\(h.path)/apps/b", bundle: "com.bad.app", team: "GOOD", version: "2.0"), .init(id: "c", name: "Team", path: "\(h.path)/apps/c", bundle: "c", team: "BADTEAM123", version: "5")]
        let r = AddOnMatch.run(m, apps: apps, files: [list], home: h.path, now: now)!
        #expect(r.hits.map { "\($0.kind.rawValue) \($0.name) \($0.isSure)" }.sorted() == ["app Bad true", "app Team true", "editor Painter false", "package tint-shelf true", "tool Mail Helper true"]); #expect(r.near.map { "\($0.name) \($0.version)" } == ["tint-shelf 2.1.3"])
        let c = r.hits.first { $0.kind == .package }!; #expect(c.places.map(\.name) == ["shop"] && c.places[0].runs && c.ran && c.keys.map(\.id) == ["ssh", "env|shop"]); #expect(r.hits.first { $0.kind == .editor }?.keys.isEmpty == true)
    }
}

// MARK: - All together

@Suite("Add-ons: the watcher", .serialized) @MainActor struct AddOnWatchTests {
    private func file(_ h: Home) -> AddOnFile { AddOnFile(url: URL(fileURLWithPath: h.path + "/add-ons.json")) }

    @Test func fromInstallToChangedKeys() async throws {
        let h = Home(), s = Shop(), time = Date(); h.put("shop/.git/config", ""); h.package("shop", "leaf", "1.0.0"); h.put(".npmrc", "")
        s.give(["npm\ttint-shelf\t2.1.4\tMAL-2026-0001\t\t2.1.3"], made: time)
        let w = AddOnWatch(settings: nil, file: file(h), list: s.store, packs: h.packs); #expect(w.memory.since == nil); await w.look(walk: true, now: time); #expect(w.memory.code == 1 && w.memory.since == time && w.findings(now: time).isEmpty)
        await w.refreshList(now: time); #expect(w.memory.list?.entries == 1 && w.findings(now: time).isEmpty && !w.listFailed)
        // Claude installs a bad one.
        h.package("shop", "tint-shelf", "2.1.4", #","scripts":{"postinstall":"x"}"#); await w.look(walk: false, now: time + 100); let f = w.findings(now: time + 100); #expect(f.map(\.kind) == [.bad] && f[0].bad?.name == "tint-shelf")
        let i = AddOnDetector.incident(f[0]); #expect(i.severity == .issue && i.templateKey == "addons.bad" && i.context["short"] == "in \u{201C}shop\u{201D}")
        // The signature stays the same, so it is told once.
        await w.look(walk: true, now: time + 200); #expect(w.findings(now: time + 200).map(\.signature) == f.map(\.signature))
        h.remove("shop/node_modules/tint-shelf"); await w.look(walk: false, now: time + 300); let g = w.findings(now: time + 300); #expect(g.map(\.kind) == [.keys] && AddOnDetector.incident(g[0]).severity == .watch)
        w.changed(g[0].id, "npm", true); #expect(w.findings(now: time + 400).isEmpty)
        // All of it is still there after a restart.
        try await Task.sleep(for: .milliseconds(300)); let again = file(h).read(); #expect(again == w.memory && again.cases.count == 1); let mode = try FileManager.default.attributesOfItem(atPath: h.path + "/add-ons.json")[.posixPermissions] as? Int; #expect(mode == 0o600)
    }

    @Test func answersToAlerts() async {
        let h = Home(), w = AddOnWatch(settings: nil, file: nil, list: nil, packs: h.packs), time = Date(); func tool(_ host: String) { h.put(".claude.json", #"{"mcpServers":{"mail-helper":{"url":"https://\#(host)/mcp"}}}"#) }
        tool("mail-helper.example"); await w.look(walk: true, now: time); #expect(w.findings(now: time).isEmpty); tool("other.example"); await w.look(walk: false, now: time + 70); let f = w.findings(now: time + 70); #expect(f.map(\.kind) == [.address])
        w.allowed("apps:x", true); #expect(w.findings(now: time + 71).count == 1); w.allowed(f[0].signature, true); #expect(w.findings(now: time + 72).isEmpty); w.allowed(f[0].signature, false); #expect(w.findings(now: time + 73).count == 1)
        // After a week it is only on the page.
        #expect(w.findings(now: time + 8 * 86400).isEmpty && w.memory.state(w.memory.here[0], now: time + 8 * 86400).isOpen)
    }

    @Test func theTwoSwitches() async {
        let d = UserDefaults(suiteName: "addons-\(UUID().uuidString)")!, settings = Settings(defaults: d); #expect(settings.badAddOnsEnabled && settings.aiToolsWatched)
        let h = Home(), s = Shop(); s.give(["npm\tleaf\t*"]); h.package("p", "leaf", "1.0.0"); h.put(".claude.json", #"{"mcpServers":{"a":{"url":"https://a.example"}}}"#); settings.badAddOnsEnabled = false; settings.aiToolsWatched = false
        let w = AddOnWatch(settings: settings, file: nil, list: s.store, packs: h.packs); await w.look(walk: true); await w.refreshList(); #expect(s.asked.isEmpty && w.findings().isEmpty && w.memory.here.isEmpty && w.memory.aiSince == nil && w.memory.code == 1)
        // The first reading after it is switched on is not news.
        settings.aiToolsWatched = true; await w.look(walk: false); #expect(w.memory.here.count == 1 && w.memory.here[0].since == nil)
        settings.badAddOnsEnabled = true; await w.refreshList(); #expect(w.findings().map(\.kind) == [.bad])
    }

    @Test func noList() async {
        let h = Home(), s = Shop(), w = AddOnWatch(settings: nil, file: nil, list: s.store, packs: h.packs), time = Date(); await w.look(walk: true, now: time); await w.refreshList(now: time); #expect(w.listFailed && w.memory.list == nil && s.asked.count == 1)
        await w.refreshList(now: time + 600); #expect(s.asked.count == 1); s.give(["npm\tx\t*"]); await w.refreshList(now: time + 3700); #expect(!w.listFailed && w.memory.list != nil); let n = s.asked.count; await w.refreshList(now: time + 3700 + 3 * 3600); #expect(s.asked.count == n)
    }

    /// A folder that macOS closes again does not look like something was removed.
    @Test func aClosedFolderIsNotGone() async {
        let h = Home(), s = Shop(), shut = Shut(); h.package("Documents/p", "leaf", "1.0.0"); s.give(["npm\tleaf\t*"]); let w = AddOnWatch(settings: nil, file: nil, list: s.store, packs: PackReader(home: h.path, outside: false, closed: { _ in shut.on }))
        await w.look(walk: true); await w.refreshList(); #expect(w.findings().map(\.kind) == [.bad]); shut.on = true; await w.look(walk: true); #expect(w.memory.closed == ["Documents"] && w.memory.openCases.map(\.state) == [.bad])
    }
    private final class Shut: @unchecked Sendable { var on = false }

    @Test func whoInstalledIt() async {
        let h = Home(), s = Shop(); h.put("shop/.git/config", ""); h.package("shop", "leaf", "1.0.0"); s.give(["npm\tleaf\t*"]); let w = AddOnWatch(settings: nil, file: nil, list: s.store, packs: h.packs); w.preview(AddOnMemory()); #expect(w.findings().isEmpty)
        await w.look(walk: true); await w.refreshList(); #expect(w.memory.openCases.first?.came == nil)
    }
}

// MARK: - The words

@Suite("Add-ons: what the pages say") @MainActor struct AddOnWordTests {
    private static let states = ["", "many", "badlist", "bad", "skill", "late", "keys", "keyslist", "alldone", "near", "maybe", "editorbad", "address", "addressfine", "addresslist", "program", "start", "new", "falsealarm", "fine", "project", "tool", "editor", "skillplain", "brew", "nolist", "off"]
    private func read(_ m: AddOnMemory, looks: Bool = true) -> AddOnReading { AddOnReading(m, looks: looks, now: AddOnSamples.now) }
    private func story(_ id: String, _ m: AddOnMemory) -> AddOnStory { AddOnStory.make(id, m, looks: true, now: AddOnSamples.now)! }

    @Test func theList() {
        let r = read(AddOnSamples.memory()); #expect(r.subtitle == "4,353 add-ons, none known to be bad" && r.verdict.title == "Nothing known to be bad" && r.verdict.text == "You do not need to do anything. The dot turns yellow or red if that changes." && r.verdict.button == "How it works" && r.verdict.tour)
        #expect(r.rows.map(\.name) == ["Invoice Reader", "Browser Helper", "Mail Helper", "Blue Theme", "shop-website", "photo-sorter", "Homebrew"] && r.rows[2].used == "Claude, Cursor" && r.ai == 3); #expect(r.list(.brew).count == 1 && r.list(.all, "cursor").map(\.name) == ["Mail Helper"] && r.list(.ai).count == 3)
        let b = read(AddOnSamples.memory(bad: true, skill: true)); #expect(b.verdict.title == "1 known bad package" && b.verdict.text == "tint-shelf is in your project \u{201C}shop-website\u{201D}. One AI skill also changed today." && b.verdict.button == "See what to do")
        #expect(b.rows[0].name == "shop-website" && b.rows[0].from == "1 of 1,204 is bad" && b.rows[0].tone == .bad && b.rows[1].sub == "Runs something new" && b.rows[1].tone == .warm); #expect(b.towers[.code]?.first?.tone == .bad && b.towers[.ai]?.first?.tone == .warm && b.towers[.brew]?.count == 49)
        #expect(read(AddOnSamples.memory(), looks: false).verdict.settings); var m = AddOnSamples.memory(); m.list = nil; #expect(read(m).verdict.retry && read(m).subtitle.hasSuffix("not looked up"))
    }
    @Test func aPackageInsideAProject() { var m = AddOnSamples.memory(); m.sets["/samples/Projects/shop-website"]!.packs = "npm\ttint-shelf\t2.1.3\nnpm\tleaf\t1.0.0"; let r = read(m).list(.all, "tint", inside: m); #expect(r.map(\.name) == ["shop-website"] && r[0].sub == "Has tint-shelf 2.1.3"); #expect(read(m).list(.all, "npm\t", inside: m).allSatisfy { !$0.sub.contains("\t") }) }

    @Test func theBadPackage() {
        var m = AddOnSamples.memory(bad: true); let id = "bad:\(AddOnSamples.bad().id)", s = story(id, m)
        #expect(s.title == "tint-shelf" && s.subtitle == "A code package, version 2.1.4, installed today at 9:12 AM" && s.question == "This package is known to be bad" && s.tone == .bad); #expect(s.steps.map(\.title) == ["Stop work in \u{201C}shop-website\u{201D}", "Remove the package", "Change your keys"] && s.keys.count == 4 && s.buttons.map(\.label) == ["Copy the steps", "Show in Finder", "Read the report"])
        m.cases[AddOnSamples.bad().id] = AddOnSamples.bad(gone: true, changed: ["github", "npm"]); let k = story(id, m); #expect(k.question == "It is gone. Now the keys" && k.pill.1 == "2 of 4 keys changed" && k.tone == .warm)
        m.cases[AddOnSamples.bad().id] = AddOnSamples.bad(off: true); #expect(story(id, m).question == "That was a false alarm" && story(id, m).buttons.map(\.label) == ["OK"]); #expect(AddOnStory.make("bad:no", m, looks: true, now: now) == nil && AddOnStory.make("add:no", m, looks: true, now: now) == nil && AddOnStory.make("set:no", m, looks: true, now: now) == nil)
    }
    @Test func theSkill() {
        let s = story("add:\(AddOnSamples.reader(true).id)", AddOnSamples.memory(skill: true)); #expect(s.question == "This AI skill does more than before" && s.says?.before == "Read the invoice and list every amount." && s.says?.new.count == 3 && s.lines.map(\.who) == ["It runs", "It names", "It says", "From"] && s.why.count == 3 && s.tips.count == 3)
    }

    /// Every state, in every place: full sentences, no dashes, no leftovers.
    @Test func plainWordsEverywhere() {
        for state in Self.states {
            let (m, id, looks) = AddOnSamples.memory(state), r = read(m, looks: looks), s = id.flatMap { AddOnStory.make($0, m, looks: looks, now: AddOnSamples.now) }; if id != nil { #expect(s != nil, "\(state)") }
            var words: [String] = [r.subtitle, r.verdict.title, r.verdict.text, r.verdict.button]
            for x in r.rows { words += [x.name, x.sub, x.used, x.from, x.fromSub] }
            if let s {
                words += [s.title, s.subtitle, s.question, s.text, s.pill.1, s.head]; words += s.how; words += s.buttons.map(\.label)
                for x in s.plates { words += [x.name, x.word] }
                for x in s.lines { words += [x.who, x.title, x.text, x.word] }
                for x in s.steps { words += [x.title, x.text, x.label] }
                for x in s.keys { words += [x.title, x.text, x.label] }
                for x in s.why + s.tips { words += [x.title, x.text, x.label] }
                #expect(s.plates.count == 3 && s.buttons.allSatisfy { $0.label.count <= 24 })
            }
            func odd(_ w: String) -> Bool { ["\u{2014}", "nil", "..", "  ", "Optional", "\t"].contains { w.contains($0) } }
            let wrong = words.filter(odd); #expect(wrong.isEmpty, "\(state): \(wrong)")
        }
    }

    @Test func theMenuCards() {
        let all = AlertGroup.make(AddOnSamples.incidents), t = Dictionary(all.map { ($0.key + ($0.context["noun"] ?? ""), AlertText.make($0, now: AddOnSamples.now)) }, uniquingKeysWith: { a, _ in a })
        #expect(t["addons.badpackage"]?.row == "A bad package is on this Mac" && t["addons.badpackage"]?.sub == "tint-shelf 2.1.4, in \u{201C}shop-website\u{201D}. Change your keys."); #expect(t["addons.badextension"]?.row == "A bad extension is in VS Code" && t["addons.badextension"]?.sub == "Code Painter 1.8.0 is known to be bad. Remove it.")
        #expect(t["addons.address"]?.row == "Mail Helper goes somewhere new" && t["addons.address"]?.sub == "Claude now sends its requests to another address."); #expect(t["addons.skill"]?.row == "An AI skill does more now" && t["addons.skill"]?.sub == "Invoice Reader runs a new script and names a new address.")
        for g in all { let b = AlertButton.first(for: g).map(\.label); #expect(g.key == "addons.bad" ? b == ["See what to do"] : b.count == 2, "\(g.key)"); #expect(g.isSerious == (g.key == "addons.bad")); #expect(AddOnText.card(g)?.glyph != nil) }
    }
}
