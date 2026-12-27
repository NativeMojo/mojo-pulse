import AppKit
import Foundation
import Testing
@testable import MojoPulse

/// The real app on a real download disk, copied to a folder of its own. Runs
/// only when asked: PULSE_DISK="/Volumes/MojoPulse 1.23.0" swift test --filter PlaceLiveCheck
@Suite struct PlaceLiveCheck {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PULSE_DISK"] != nil)) func theRealOneFromTheDisk() throws {
        let app = URL(fileURLWithPath: ProcessInfo.processInfo.environment["PULSE_DISK"]!).appendingPathComponent("MojoPulse.app"), files = FileManager.default
        #expect(AppPlace.isDisk(app) && !AppPlace.isDisk(URL(fileURLWithPath: "/Applications/MojoPulse.app")))
        let apps = files.temporaryDirectory.appendingPathComponent("apps-\(UUID().uuidString)"); defer { try? files.removeItem(at: apps) }
        let start = Date(), to = try AppPlace.copy(app, to: apps) { _ in Issue.record("nothing was there") }
        print("copied and checked in \(Date().timeIntervalSince(start)) s")
        #expect(AppPlace.isSame(to, as: app))
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/spctl"); p.arguments = ["--assess", "--type", "execute", to.path]; try p.run(); p.waitUntilExit()
        #expect(p.terminationStatus == 0, "macOS accepts the copy")
    }
}
