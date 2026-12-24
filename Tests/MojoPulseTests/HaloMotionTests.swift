import AppKit
import Testing
@testable import MojoPulse

private final class InUse: NSWindow { var inUse = true; override var isKeyWindow: Bool { inUse } }

/// Runs the real layers in an off-screen window: they must move, freeze where
/// they are, and carry on from there.
@Suite(.serialized) @MainActor struct HaloMotionTests {
    private func window(_ view: NSView) -> InUse {
        let w = InUse(contentRect: NSRect(x: -30000, y: -30000, width: 400, height: 100), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; view.frame = NSRect(x: 0, y: 0, width: 400, height: 100); w.contentView = view; w.orderFrontRegardless(); view.layoutSubtreeIfNeeded(); CATransaction.flush()
        return w
    }
    private func drift(_ v: HaloStage) -> CGFloat? { v.stage.sublayers?.first?.presentation()?.transform.m41 }

    @Test func waveMovesFreezesAndResumes() async throws {
        let system = HaloStage.moves(key: true, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
        try #require(system, "This Mac asks for less movement, so there is nothing to see")
        let v = HaloWave.Stage(frame: .zero), w = window(v); defer { w.close() }
        #expect(v.stage.sublayers?.count == 4 && v.stage.speed == 1)
        let a = try #require(drift(v)); try await Task.sleep(for: .milliseconds(400)); let b = try #require(drift(v))
        #expect(a != b)
        w.inUse = false; v.settle(); CATransaction.flush()
        #expect(v.stage.speed == 0)
        let c = try #require(drift(v)); try await Task.sleep(for: .milliseconds(300)); let d = try #require(drift(v))
        #expect(abs(c - d) < 0.001 && abs(c - b) < 1)
        w.inUse = true; v.settle(); CATransaction.flush()
        let e = try #require(drift(v)); #expect(abs(e - d) < 1)
        try await Task.sleep(for: .milliseconds(300)); #expect(try #require(drift(v)) != e)
    }

    @Test func ringTurnsOnlyWhileWorking() async throws {
        let v = RingStage(frame: .zero), w = window(v); defer { w.close() }
        #expect(v.stage.sublayers?.first?.animationKeys() == nil)
        v.turning = true; v.refresh()
        #expect(v.stage.sublayers?.first?.animationKeys() == ["turn"] || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || ProcessInfo.processInfo.isLowPowerModeEnabled)
        v.turning = false; v.refresh()
        #expect(v.stage.sublayers?.first?.animationKeys() == nil)
    }
}
