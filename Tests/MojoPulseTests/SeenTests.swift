import AppKit
import SwiftUI
import Testing
@testable import MojoPulse

/// Nothing moves in a window nobody can see. An endless animation that is told to
/// stop has to really stop: it used to go on for as long as the window existed.
@MainActor @Suite(.serialized) struct SeenTests {
    /// Counts how often SwiftUI asks for the next step.
    private final class Steps { var n = 0 }
    private struct Step: GeometryEffect {
        var at: Double; let steps: Steps
        var animatableData: Double { get { at } set { at = newValue } }
        func effectValue(size: CGSize) -> ProjectionTransform { steps.n += 1; return ProjectionTransform(CGAffineTransform(translationX: 0, y: at)) }
    }
    private struct Moving: View {
        let steps: Steps, moves: Bool
        @State private var up = false
        var body: some View { Color.red.frame(width: 20, height: 20).modifier(Step(at: up ? -7 : 0, steps: steps)).floats($up, moves: moves) }
    }
    private struct Root: View {
        let steps: Steps; var moves = true
        @State private var seen = true
        var body: some View { Moving(steps: steps, moves: moves).frame(width: 100, height: 100).environment(\.isSeen, seen).background(WindowSeen { seen = $0 }) }
    }
    private func open(_ v: Root) -> AwayWindow {
        let w = AwayWindow(contentRect: NSRect(x: -30000, y: -30000, width: 100, height: 100), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = NSHostingView(rootView: v); w.alphaValue = 0; w.orderFrontRegardless(); w.setFrameOrigin(NSPoint(x: -30000, y: -30000)); return w
    }
    /// A busy Mac draws late, so both wait for what they look for.
    private func moves(_ s: Steps) async throws -> Bool { let a = s.n; for _ in 0..<100 { try await Task.sleep(for: .milliseconds(100)); if s.n - a > 5 { return true } }; return false }
    private func rests(_ s: Steps) async throws -> Bool { for _ in 0..<12 { let a = s.n; try await Task.sleep(for: .milliseconds(700)); if s.n == a { return true } }; return false }

    @Test func movesOnlyWhileSeen() async throws {
        let s = Steps(), w = open(Root(steps: s)); defer { w.orderOut(nil) }
        #expect(try await moves(s)); w.show(false); #expect(try await rests(s)); w.show(true); #expect(try await moves(s))
    }
    @Test func neverMovesForThoseWhoAskedForLessMotion() async throws {
        let s = Steps(), w = open(Root(steps: s, moves: false)); defer { w.orderOut(nil) }
        #expect(try await rests(s)); w.show(false); w.show(true); try await Task.sleep(for: .milliseconds(300)); let n = s.n; try await Task.sleep(for: .milliseconds(700)); #expect(s.n == n)
    }
    /// No picture of the window may bring back its own endless animation.
    @Test func everyEndlessMoveGoesThroughOnePlace() throws {
        let src = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/MojoPulse")
        let files = FileManager.default.enumerator(at: src, includingPropertiesForKeys: nil)!.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        // Old views that no page of the window opens.
        let old: Set = ["ProcessInspectorView.swift", "BluetoothSonarView.swift"]
        let bad = try files.filter { !old.contains($0.lastPathComponent) }.filter { try String(contentsOf: $0, encoding: .utf8).split(separator: "\n").contains { $0.contains("withAnimation") && $0.contains("repeatForever") } }.map(\.lastPathComponent)
        #expect(files.count > 100); #expect(bad.isEmpty)
    }
}
