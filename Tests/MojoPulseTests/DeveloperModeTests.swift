import Foundation
import Testing
@testable import MojoPulse

private let home = NSHomeDirectory()

@Suite struct DeveloperModeTests {
    private func flagged(_ path: String, developer: Bool) -> Bool {
        ProcessPosture.quickFlags(path: path, name: (path as NSString).lastPathComponent, developer: developer).contains {
            if case .suspiciousLocation = $0 { return true } else { return false }
        }
    }

    @Test("Development folders only pass while it is on", arguments: [
        home + "/.cargo/bin/tool", home + "/Projects/app/.venv/bin/python", home + "/Projects/app/.build/debug/App", "/private/tmp/go-build123456/b001/exe/main",
        home + "/Projects/site/.worktrees/new-page/node_modules/@esbuild/darwin-arm64/bin/esbuild",
    ])
    func folders(path: String) {
        #expect(!flagged(path, developer: true))
        #expect(flagged(path, developer: false))
    }

    @Test("It never excuses other places", arguments: [home + "/.hidden/tool", "/private/tmp/dropper", home + "/Downloads/tool"])
    func others(path: String) { #expect(flagged(path, developer: true)) }

    @Test func aCompilerIsKnownByNameAndPlace() {
        #expect(ProcessPosture.isCompiler(name: "rustc", path: home + "/.rustup/toolchains/stable/bin/rustc"))
        #expect(ProcessPosture.isCompiler(name: "swift-frontend", path: "/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift-frontend"))
        #expect(!ProcessPosture.isCompiler(name: "clang", path: home + "/Downloads/clang"))
        #expect(!ProcessPosture.isCompiler(name: "clang", path: ""))
        #expect(!ProcessPosture.isCompiler(name: "node", path: "/opt/homebrew/bin/node"))
    }

    @Test @MainActor func busyCompilersAreQuietOnlyWhileItIsOn() {
        func opened(_ quiet: Bool, _ p: ProcInfo) -> Int {
            let b = Bench(multi: { _ in [RunawayProcessDetector(isEnabled: { true }, quietAboutCompilers: { quiet })] })
            for t in stride(from: 0.0, to: 90, by: 10) {
                var s = ProcessSnapshot.empty; s.sampled = true; s.sampledAt = t0.addingTimeInterval(t); s.hot = [p]
                b.tick(signals(at: t, processes: s))
            }
            return b.opened.count
        }
        let rustc = ProcInfo(pid: 1, name: "rustc", path: home + "/.rustup/toolchains/stable/bin/rustc", cpuPercent: 180, memoryBytes: 0)
        #expect(opened(true, rustc) == 0); #expect(opened(false, rustc) == 1)
        #expect(opened(true, ProcInfo(pid: 2, name: "stuck", path: "/Applications/Stuck.app/Contents/MacOS/stuck", cpuPercent: 180, memoryBytes: 0)) == 1)
    }

    @Test @MainActor func itStartsOn() {
        let name = "developer-mode-test-\(UUID().uuidString)", d = UserDefaults(suiteName: name)!; defer { d.removePersistentDomain(forName: name) }
        #expect(Settings(defaults: d).developerMode)
    }
}
