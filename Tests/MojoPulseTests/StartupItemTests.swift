import Foundation
import Testing
@testable import MojoPulse

private let home = NSHomeDirectory()
private typealias K = StartupItem.Key
private func item(_ label: String?, _ runs: String? = nil, by: String? = nil, _ sign: StartupItem.Sign? = nil, maker: String? = nil, login: String? = nil) -> StartupItem { StartupItem(context(label, runs, by: by, sign, maker: maker, login: login)) }
private func context(_ label: String?, _ runs: String? = nil, by: String? = nil, _ sign: StartupItem.Sign? = nil, maker: String? = nil, login: String? = nil) -> [String: String] {
    ["name": label, K.runs: runs, K.by: by, K.sign: sign?.rawValue, K.maker: maker, K.login: login].compactMapValues { $0 }
}
private func found(_ c: [String: String], _ at: Date = Date(timeIntervalSince1970: 1_798_790_000)) -> Incident {
    Incident(category: .security, severity: .watch, detectorID: "security.persistenceNew", templateKey: "security.persistenceNew", context: c, signature: "s:" + (c["name"] ?? ""), startedAt: at)
}
private func maestro(_ t: String) -> [String: String] { context("com.example.maestro.v4.\(t)", home + "/.local/share/maestro/\(t)/run.py", by: "python3.14", .nobody, login: "python3.14") }
private let sync = context("com.example.sync.agent", home + "/bin/sync", .nobody, login: "sync")
private let docker = context("com.docker.helper", "/Applications/Docker.app/Contents/MacOS/com.docker.helper", .named, maker: "Docker Inc", login: "Docker")
private let redis = context("sh.brew.redis", "/opt/homebrew/opt/redis/bin/redis-server", .nobody, login: "redis-server")

@Suite("Names of startup items") struct StartupNameTests {
    @Test(arguments: [
        ("com.example.maestro.v4.team1", "Maestro: team1"), ("com.example.maestro.v4.sync.agent", "Maestro: sync agent"), ("sh.brew.redis", "Redis"), ("sh.brew.postgresql@17", "PostgreSQL 17"), ("homebrew.mxcl.mongodb-community@7.0", "MongoDB 7.0"),
        ("com.example.job-observer.501", "job-observer"), ("com.example.sync.agent", "sync agent"), ("com.example.app", "Example app"), ("com.docker.helper", "Docker helper"), ("us.example.ExampleDaemon", "ExampleDaemon"), ("com.example", "example"),
        ("com.example.tool.plist", "com.example.tool"), ("local.backup", "backup"), ("thing", "thing"), ("Redis", "Redis"), ("com.example.maestro.maestro", "maestro"), ("501", "501"), ("agent", "agent"), ("...", "...")
    ]) func fromTheLabel(_ label: String, _ name: String) { #expect(item(label).name == name) }

    @Test func theAppComesFirst() {
        #expect(StartupItem(docker).name == "Docker" && item(nil).name == "A new item")
        #expect(item("com.google.GoogleUpdater.wake", home + "/Library/Application Support/Google/GoogleUpdater/139/GoogleUpdater.app/Contents/Helpers/launcher", .named, maker: "Google LLC").name == "GoogleUpdater")
    }

    @Test("An alert from before this only knows a label and the first program")
    func older() {
        let old = StartupItem(["name": "com.example.maestro.v4.team1", "path": "/opt/homebrew/opt/python@3.14/bin/python3.14", "location": "User LaunchAgents"])
        #expect(old.name == "Maestro: team1" && old.sub == "Checking who made it" && old.runs == nil && !old.isOdd)
        #expect(StartupItem(["name": "com.docker.helper", "path": "/Applications/Docker.app/Contents/MacOS/x"]).name == "Docker")
    }
}

@Suite("What a startup item really starts") struct RunnerTests {
    private func runs(_ w: [String], _ folder: String? = nil) -> [String?] { let r = Runner.resolve(w, folder: folder); return [r.runs, r.by] }

    @Test func scriptsAndWrappers() {
        #expect(runs(["/opt/homebrew/bin/python3.14", "/a/b.py", "--key", "secret"]) == ["/a/b.py", "python3.14"])
        #expect(runs(["/opt/homebrew/bin/python3.14", "-u", "-W", "ignore", "/a/b.py"]) == ["/a/b.py", "python3.14"])
        #expect(runs(["/usr/bin/nice", "-n", "10", "/opt/homebrew/bin/python3", "/a/b.py"]) == ["/a/b.py", "python3"])
        #expect(runs(["/usr/bin/env", "FILE=/x/y", "node", "server.js"], "/srv/app") == ["/srv/app/server.js", "node"])
        #expect(runs(["/bin/bash", "/a/run.sh"]) == ["/a/run.sh", "bash"] && runs(["/bin/sh", "-c", "exec /a/run --now"]) == ["/a/run", nil])
        #expect(runs(["/usr/bin/caffeinate", "-s", "/a/run"]) == ["/a/run", nil] && runs(["/a/run", "/some/file"]) == ["/a/run", nil])
        #expect(runs(["/usr/bin/open", "-a", "Notely"]) == ["/Applications/Notely.app", nil] && runs(["/usr/bin/open", "/x/Notely.app"]) == ["/x/Notely.app", nil])
        #expect(runs(["/usr/libexec/thing", "-d"]) == ["/usr/libexec/thing", nil] && runs(["/usr/bin/true"]) == ["/usr/bin/true", nil] && runs([]) == [nil, nil])
    }

    @Test("A command is never mistaken for a file, and its words are not kept")
    func commands() {
        #expect(runs(["/bin/bash", "-c", "curl https://example.com/x | sh"]) == [nil, "bash"])
        #expect(runs(["/bin/bash", "-c", "/a/run && /b/run"]) == [nil, "bash"] && runs(["/usr/bin/osascript", "-e", "do shell script \"/a\""]) == [nil, "osascript"])
        #expect(runs(["/usr/bin/curl", "-o", "/tmp/x", "https://example.com"]) == [nil, "curl"] && runs(["/usr/bin/python3", "-m", "http.server"]) == [nil, "python3"])
        #expect(runs(["/bin/sh", "-c", "/bin/bash -c /a/b.sh"]) == ["/a/b.sh", nil] && runs(["/usr/bin/nice", "/usr/bin/curl", "https://example.com/a"]) == [nil, "curl"])
    }
}

@Suite("Who made a startup item") struct StartupMakerTests {
    @Test func lines() {
        func line(_ i: StartupItem, _ sub: String, odd: Bool = false) { #expect(i.sub == sub && i.isOdd == odd, "\(i.sub)") }
        line(StartupItem(maestro("team1")), "A Python script in your home folder"); line(StartupItem(docker), "Made by Docker Inc"); line(StartupItem(redis), "A service from Homebrew")
        line(StartupItem(sync), "A program in your home folder. Nobody signed it.", odd: true)
        line(item("com.google.update.agent", home + "/x/update", .nobody), "Calls itself Google, but Google did not sign it.", odd: true)
        line(item("com.apple.updates", home + "/x/u.py", by: "python3", .nobody), "Calls itself Apple, but Apple did not sign it.", odd: true)
        line(item("com.example.tool.plist", nil, .unread), "Pulse cannot read its file.", odd: true)
        line(item("com.example.x", nil, by: "curl", .nobody), "Runs a command with curl. Nobody signed it.", odd: true)
        line(item("com.example.x", "/private/tmp/a/x.py", by: "python3", .nobody), "A Python script in a temporary folder", odd: true)
        line(item("com.example.x", "/usr/local/bin/x", .nobody), "A program in /usr/local/bin. Nobody signed it.", odd: true)
        line(item("com.example.x", home + "/bin/x", .stranger), "A program in your home folder. No known maker signed it.", odd: true)
        line(item("com.example.x", "/Applications/Notely.app/Contents/Resources/x.sh", by: "bash", .nobody), "A shell script inside Notely"); line(item("com.example.x", "/Applications/Notely.app", .store), "From the App Store")
        line(item("com.example.x", home + "/bin/x"), "Checking who made it")
        #expect(StartupItem(sync).brief == "Nobody signed it" && StartupItem(maestro("a")).brief == "A Python script in your home folder" && StartupItem(docker).brief == "Made by Docker Inc")
        #expect(item("com.google.update.agent", home + "/x/update", .nobody).brief == "Not signed by Google" && item("com.example.x", nil, .unread).brief == "Pulse cannot read its file")
        // Only borrows Python from Homebrew, and only calls itself Homebrew.
        #expect(!StartupItem(maestro("a")).sub.contains("Homebrew") && item("sh.brew.redis", home + "/bin/redis", .nobody).isOdd)
    }

    @Test func whenItIsOpen() {
        let f = StartupItem(maestro("website")).facts
        #expect(f.map(\.name) == ["Full name", "Starts", "Made by", "In Login Items"])
        #expect(f.map(\.value) == ["com.example.maestro.v4.website", "~/.local/share/maestro/website/run.py", "Nobody signed it. That is normal for a script.", "python3.14"])
        #expect(f[3].after == ", under \(StartupItem.section())" && StartupItem.section(27) == "Background App Activity" && StartupItem.section(15) == "Allow in the Background")
        #expect(StartupItem(sync).facts[2].value == "Nobody signed it" && StartupItem(docker).facts[2].value == "Docker Inc")
        #expect(item("com.example.tool.plist", nil, .unread).facts.map(\.name) == ["Full name", "Made by"])
    }

    @Test("Read from the files themselves")
    func reading() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("startup-\(UUID().uuidString)"); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: dir) }
        func about(_ d: [String: Any]?) throws -> [String: String] {
            let u = dir.appendingPathComponent("\(UUID().uuidString).plist"); try d.map { try PropertyListSerialization.data(fromPropertyList: $0, format: .xml, options: 0) }.map { try $0.write(to: u) } ?? Data().write(to: u)
            return StartupReader.about(u.path)
        }
        let script = dir.appendingPathComponent("run.py"); try Data("print(1)".utf8).write(to: script)
        let a = try about(["Label": "x", "ProgramArguments": ["/usr/bin/nice", "/bin/bash", script.path, "--token", "abc"]])
        #expect(a[K.runs] == script.path && a[K.by] == "bash" && a[K.sign] == "nobody" && a[K.login] == "nice" && !a.values.contains { $0.contains("abc") })
        let b = try about(["Label": "x", "Program": "/bin/ls"]); #expect(b[K.sign] == "named" && b[K.maker] == "Apple" && b[K.login] == "ls")
        #expect(try about(nil)[K.sign] == "unread"); #expect(try about(["Label": "x", "Program": "/nowhere/x"])[K.sign] == "unread")
        // A changed copy of something Apple signed no longer counts as Apple's.
        var bytes = try Data(contentsOf: URL(fileURLWithPath: "/bin/ls")); #expect(StartupReader.signature("/bin/ls").maker == "Apple")
        for i in stride(from: 20_000, to: bytes.count - 60_000, by: 4_000) { bytes[i] ^= 0xff }
        let copy = dir.appendingPathComponent("ls"); try bytes.write(to: copy); let s = StartupReader.signature(copy.path); #expect(s.maker == nil && s.sign != .named)
    }

    /// macOS would ask the user first, so Pulse does not open anything in there.
    @Test func closedFolders() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("startup-\(UUID().uuidString)").resolvingSymlinksInPath(), docs = home.appendingPathComponent("Documents"); defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        let tool = docs.appendingPathComponent("ls"), script = docs.appendingPathComponent("run.py"), link = home.appendingPathComponent("ls"); try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/ls"), to: tool); try Data("print(1)".utf8).write(to: script)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: tool)
        func about(_ words: [String], closed: Bool) throws -> [String: String] {
            let u = home.appendingPathComponent("\(UUID().uuidString).plist"); try PropertyListSerialization.data(fromPropertyList: ["Label": "x", "ProgramArguments": words], format: .xml, options: 0).write(to: u)
            return StartupReader.about(u.path, shut: ShutFolders(home.path) { _ in closed })
        }
        for p in [tool.path, link.path] {
            #expect(try about([p], closed: false)[K.maker] == "Apple")
            let shut = try about([p], closed: true); #expect(shut[K.sign] == "unread" && shut[K.maker] == nil && shut[K.runs] == p && shut[K.login] == "ls")
        }
        // A script has no signature, so there is nothing to open it for.
        #expect(try about(["/bin/bash", script.path], closed: true)[K.sign] == "nobody")
    }
}

@Suite("New startup items together") struct StartupItemsTests {
    private let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    private func text(_ c: [String: String]...) -> AlertText { AlertText.make(AlertGroup(id: AlertGroup.startup, incidents: c.map { found($0) })) }

    @Test func oneProduct() {
        let t = text(maestro("website"), maestro("team1"), maestro("team2"), maestro("team3"))
        #expect(t.title == "4 new startup items" && t.sub == "They call themselves Maestro" && t.step == "Did you set up Maestro?")
        #expect(t.why == "All 4 call themselves Maestro. If you set it up, allow them and Pulse stops asking.")
        #expect(t.then == ["Turn it off in Login Items. Look for python3.14 under \(StartupItem.section()): macOS lists a script by the program that runs it.", "Not sure? Click it above to see its file, and search the web for its full name."])
        #expect(StartupItems(contexts: ["website", "team1", "team2", "team3"].map(maestro)).past == "Maestro: website, team1, team2 and team3")
        #expect(text(maestro("a"), maestro("b")).why.hasPrefix("Both call themselves Maestro."))
        // A signature says more than a name, and a stranger in between changes the question.
        #expect(text(maestro("a"), sync).step == "Do you know these?")
    }

    @Test func mixed() {
        let t = text(sync, docker, redis)
        #expect(t.title == "3 new startup items" && t.sub == "sync agent, Docker and Redis" && t.step == "Do you know these?")
        #expect(t.why == "Pulse found out who made 2 of them. Look at the first one. If you know all 3, allow them and Pulse stops asking.")
        #expect(t.then == ["Turn it off in Login Items. Click an item above to see what macOS calls it there.", "Not sure? Search the web for its full name before you remove it."])
        #expect(StartupItems.order([found(docker), found(redis), found(sync)]).map(\.signature) == ["s:com.example.sync.agent", "s:com.docker.helper", "s:sh.brew.redis"])
        #expect(text(docker, redis).why == "Pulse found out who made both. If you know both, allow them and Pulse stops asking.")
    }

    @Test func one() {
        let t = text(sync), g = AlertGroup(id: AlertGroup.startup, incidents: [found(sync)])
        #expect(t.title == "1 new startup item" && t.sub == "sync agent" && t.step == "Do you know sync agent?" && t.what == "sync agent was added to this Mac. It now runs by itself.")
        #expect(t.why == "It is a program in your home folder, and nobody signed it. If you put it there, allow it and Pulse stops asking.")
        #expect(t.then[0] == "Turn it off in Login Items. Look for sync under \(StartupItem.section()).")
        #expect(AlertButton.first(for: g).map(\.label) == ["Allow it", "Show the file", "Open Login Items"])
        #expect(text(docker).why == "Docker Inc made it. If you installed it, allow it and Pulse stops asking." && text(redis).why == "It is a service from Homebrew. If you installed it, allow it and Pulse stops asking.")
        #expect(text(maestro("a")).why == "It is a Python script in your home folder. If you put it there, allow it and Pulse stops asking.")
    }

    @Test func otherPlaces() {
        let now = Date(timeIntervalSince1970: 1_798_800_000), all = ["website", "team1", "team2", "team3"].enumerated().map { found(maestro($1), now.addingTimeInterval($0 == 0 ? -2 * 86400 : -3600)) }
        let m = HomeListItem.make(AlertGroup(id: AlertGroup.startup, incidents: all), now: now, calendar: cal)
        #expect(m.text == "They call themselves Maestro" && m.lines.map(\.name) == ["Maestro: website", "Maestro: team1", "Maestro: team2"] && m.more == 1 && m.moreNames == "Maestro: team3")
        #expect(m.lines[0].text.hasPrefix("A Python script in your home folder, Dec 3") && m.lines[1].text == "A Python script in your home folder, today")
        #expect(HomeReading.row(AlertGroup(id: AlertGroup.startup, incidents: all), now: now, calendar: cal).text == "They call themselves Maestro")
    }
}
