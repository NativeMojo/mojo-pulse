import Foundation
import Testing
@testable import MojoPulse

private let home = NSHomeDirectory()

@Suite struct BuildOutputTests {
    @Test("Compiler and package output is recognised", arguments: [
        "/repo/target/debug/deps/app-0123456789abcdef",
        "/repo/target/aarch64-apple-darwin/release/app",
        "/repo/.build/debug/App",
        "/repo/.build/arm64-apple-macosx/debug/App",
        "/dd/Build/Products/Debug/App.app/Contents/MacOS/App",
        "/private/tmp/go-build123456/b001/exe/main",
        "/repo/node_modules/.pnpm/esbuild/bin/esbuild",
    ])
    func recognised(path: String) {
        #expect(ProcessPosture.buildOutputRoot(path) != nil)
    }

    @Test("Folders that merely sound like build output are not", arguments: [
        "/private/tmp/build/dropper", "/private/tmp/target/dropper", "/private/tmp/debug/dropper",
        "/private/tmp/go-build/dropper", "/private/tmp/dropper", "/private/tmp/.build/dropper",
    ])
    func notRecognised(path: String) {
        #expect(ProcessPosture.buildOutputRoot(path) == nil)
    }

    private func flagsLocation(_ path: String) -> Bool {
        ProcessPosture.quickFlags(path: path, name: (path as NSString).lastPathComponent).contains {
            if case .suspiciousLocation = $0 { return true } else { return false }
        }
    }

    @Test("Dev tool folders inside a project are ordinary", arguments: [
        "/Projects/app/.worktrees/fix/target/debug/app",
        "/.codex/worktrees/ab12/app/.build/debug/App",
        "/Projects/app/.claude/worktrees/x/bin/tool",
    ])
    func projectToolFolders(sub: String) {
        #expect(!flagsLocation(home + sub))
    }

    @Test("Hidden folders that aren't a dev tool's still count", arguments: [
        "/.build/x/tool", "/.worktrees/x/tool", "/Library/.build/x/tool", "/.hidden/tool",
        "/Projects/app/.hidden/tool", "/.evil/x/.venv/bin/python",
    ])
    func hiddenFolders(sub: String) {
        #expect(flagsLocation(home + sub))
    }

    @Test func plainTempBinaryStillCounts() {
        #expect(flagsLocation("/private/tmp/updater"))
        #expect(flagsLocation("/private/tmp/claude-evil/updater"))
        #expect(!flagsLocation("/private/tmp/claude-501/work/probe"))
    }
}

@Suite struct ToolKeyTests {
    private func key(_ path: String, command: String? = nil, script: String? = nil,
                     root: @escaping (String) -> String? = { _ in nil }) -> String {
        ToolIdentity.suspectKey(name: (path as NSString).lastPathComponent, path: path, command: command,
                                scriptPath: script, bundleID: nil, projectRoot: root)
    }

    @Test func worktreesOfOneProjectShareAKey() {
        #expect(key("/u/app/.worktrees/one/target/debug/deps/a-0123456789abcdef")
                == key("/u/app/.worktrees/two/target/debug/deps/b-fedcba9876543210"))
        #expect(key("/u/app/.claude/worktrees/one/.build/debug/App") == key("/u/app/.build/debug/App"))
    }

    @Test func differentProjectsDoNot() {
        #expect(key("/u/app/target/debug/x") != key("/u/other/target/debug/x"))
    }

    @Test func temporaryFoldersShareAKey() {
        #expect(key("/var/folders/ab/cdef/T/probe.NdNGoHNz/server") == key("/private/var/folders/ab/cdef/T/probe.Kq3xZ81a/server"))
        #expect(key("/private/tmp/one") != key("/private/tmp/two"))
    }

    @Test func oneTemporaryWorkspaceIsOneTool() {
        #expect(key("/private/tmp/verify.5d8GoHNz/bin/a") == key("/private/tmp/verify.Kq3xZ81a/lib/deep/b"))
        #expect(key("/private/tmp/verify.5d8GoHNz/bin/a") != key("/private/tmp/preview.5d8GoHNz/bin/a"))
        // mktemp's default name could be anyone's.
        #expect(key("/private/tmp/tmp.5d8GoHNz/a") != key("/private/tmp/tmp.5d8GoHNz/b"))
        #expect(ToolIdentity.tempWorkspace("/private/tmp/plain/a") == nil)
    }

    @Test func argumentsDoNotChangeATool() {
        #expect(key("/u/bin/tool", command: "/u/bin/tool --port 1") == key("/u/bin/tool", command: "/u/bin/tool --port 2"))
    }

    @Test func interpretersAreKeyedByScriptOrProject() {
        let py = "/u/py/bin/python3.12"
        #expect(key(py, command: "python3.12 /u/a/x.py", script: "/u/a/x.py")
                != key(py, command: "python3.12 /u/b/y.py", script: "/u/b/y.py"))
        #expect(key(py, command: "python3.12 /u/a/x.py", script: "/u/a/x.py", root: { _ in "/u/a" })
                == key(py, command: "python3.12 /u/a/t/y.py", script: "/u/a/t/y.py", root: { _ in "/u/a" }))
    }

    @Test("Ignoring one piece of inline code never covers another")
    func inlineCodeStaysNarrow() {
        let py = "/u/py/bin/python3"
        #expect(key(py, command: "python3 -c print('a')") != key(py, command: "python3 -c import_os"))
    }
}

@Suite @MainActor struct SuspectGroupingTests {
    private let a = suspect("a", path: "/u/app/target/debug/deps/a-0123456789abcdef", pid: 10)
    private let b = suspect("b", path: "/u/app/target/debug/deps/b-fedcba9876543210", pid: 20)

    private func bench() -> Bench { Bench(multi: { [SuspectProcessDetector(isIgnored: $0)] }) }

    @Test func oneProjectIsOneCard() {
        let cards = bench().tick(signals(security: security(suspects: [b, a])))
        #expect(cards.count == 1)
        #expect(cards.first?.context["name"] == "a")
        #expect(cards.first?.context["procs"] == "2")
    }

    @Test func ignoringTheToolCoversItsNextBuild() {
        let bench = bench()
        let card = bench.tick(signals(security: security(suspects: [a])))[0]
        bench.engine.recordFeedback(.mutedForever, for: card, now: t0)
        #expect(bench.tick(signals(at: 60, security: security(suspects: [b]))).isEmpty)
    }

    @Test func ignoringOneCommandLeavesTheOthers() {
        let bench = bench()
        let card = bench.tick(signals(security: security(suspects: [a, b])))[0]
        bench.engine.muteExactCommand(of: IncidentRecord(card), now: t0)
        #expect(bench.engine.activeIncidents.isEmpty)
        #expect(bench.engine.muteScope(of: IncidentRecord(card), now: t0) == .exactCommand)

        let after = bench.tick(signals(at: 5, security: security(suspects: [a, b])))
        #expect(after.map { $0.context["name"] } == ["b"])

        bench.engine.unmute(IncidentRecord(card))
        #expect(bench.tick(signals(at: 10, security: security(suspects: [a, b])))[0].context["procs"] == "2")
    }

    @Test("An ignore saved before grouping still works")
    func legacyIgnore() {
        let bench = bench()
        bench.feedback.record(.mutedForever, signature: "security:suspect:\(djb2(a.ignoreKey))", evidenceAt: nil, now: t0)
        #expect(bench.tick(signals(security: security(suspects: [a]))).isEmpty)
        #expect(bench.tick(signals(at: 5, security: security(suspects: [b]))).count == 1)
    }

    @Test("Ignoring a tool never silences a strong signal",
          arguments: [TrustSignal.impersonation("Zoom"), .hiddenCharacters])
    func strongSignalsPierce(signal: TrustSignal) {
        let bench = bench()
        let card = bench.tick(signals(security: security(suspects: [a])))[0]
        bench.engine.recordFeedback(.mutedForever, for: card, now: t0)
        bench.engine.muteExactCommand(of: IncidentRecord(card), now: t0)

        let fake = suspect("a", path: a.path, pid: 10, signals: [.adhoc, signal])
        let cards = bench.tick(signals(at: 5, security: security(suspects: [fake])))
        #expect(cards.count == 1)
        #expect(cards.first?.severity == .issue)
    }

    @Test func strongFindingsAreNeverGrouped() {
        let fakes = [a, b].map { suspect($0.name, path: $0.path, signals: [.adhoc, .impersonation("Zoom")]) }
        #expect(bench().tick(signals(security: security(suspects: fakes))).count == 2)
    }
}

@Suite @MainActor struct ListenerGroupingTests {
    private func listener(_ port: Int, process: String = "server", path: String? = "/u/bin/server",
                          command: String? = nil, script: String? = nil) -> ListenerItem {
        ListenerItem(process: process, port: port, path: path, pid: port, command: command, scriptPath: script)
    }
    private func bench() -> Bench { Bench(multi: { [UnexpectedListenerDetector(isIgnored: $0)] }) }

    @Test func onePerAppNotPerPort() {
        let cards = bench().tick(signals(security: security(listeners: [listener(8080), listener(5173)])))
        #expect(cards.count == 1)
        #expect(cards.first?.context["port"] == "5173, 8080")
    }

    @Test func scriptsAreSeparateCards() {
        let cards = bench().tick(signals(security: security(listeners: [
            listener(1, process: "python3.12", path: "/u/py", script: "/u/a.py"),
            listener(2, process: "python3.12", path: "/u/py", script: "/u/b.py"),
        ])))
        #expect(cards.count == 2)
    }

    @Test("A test server on a random port each run logs one event")
    func randomPorts() {
        let bench = bench()
        for run in 0..<20 {
            let start = TimeInterval(run * 120)
            bench.tick(signals(at: start, security: security(listeners: [listener(50_000 + run)])))
            bench.tick(signals(at: start + 60, security: security()))
        }
        #expect(bench.log.started.count == 1)
        #expect(bench.opened.count == 1)
        #expect(bench.log.reopened.count == 19)
    }

    @Test("An ignore saved per port still covers that port only")
    func legacyIgnore() {
        let bench = bench()
        bench.feedback.record(.mutedForever, signature: "security:listener:server:8080", evidenceAt: nil, now: t0)
        #expect(bench.tick(signals(security: security(listeners: [listener(8080)]))).isEmpty)
        let cards = bench.tick(signals(at: 5, security: security(listeners: [listener(8080), listener(9000)])))
        #expect(cards.map { $0.context["port"] } == ["9000"])
    }

    @Test func portListIsShort() {
        #expect(UnexpectedListenerDetector.portList([3, 1, 2, 2]) == "1, 2, 3")
        #expect(UnexpectedListenerDetector.portList([5, 4, 3, 2, 1]) == "1, 2, 3 +2")
    }

    @Test func connectionsThatStayHereAreNotNetworkUse() {
        #expect(SecurityScanner.staysOnThisMac("127.0.0.1:5000->127.0.0.1:6000"))
        #expect(SecurityScanner.staysOnThisMac("[::1]:5000->[::1]:6000"))
        #expect(SecurityScanner.staysOnThisMac("192.0.2.4:5000->192.0.2.4:6000"))
        #expect(!SecurityScanner.staysOnThisMac("192.0.2.4:5000->198.51.100.7:443"))
    }
}
