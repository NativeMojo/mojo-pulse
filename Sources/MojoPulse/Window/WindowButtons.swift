import AppKit

/// Keeps the close, minimize and zoom buttons inside the side panel, where the
/// design has them. macOS puts them back in the corner whenever it lays the
/// title bar out again, so each time it does, they are moved once more.
@MainActor final class WindowButtons {
    /// The middle of the close button, from the window's top left corner.
    static let first = CGPoint(x: 33, y: 31)
    private weak var window: NSWindow?
    private var watching: [NSObjectProtocol] = [], placing = false

    init(_ window: NSWindow) {
        self.window = window
        let again: @Sendable (Notification) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.place() } }
        for v in [buttons.first, bar, bar?.superview].compactMap({ $0 }) {
            v.postsFrameChangedNotifications = true
            watching.append(NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: v, queue: nil, using: again))
        }
        // A new title rebuilds the bar without a word, so the window's own updates count too.
        for n in [NSWindow.didResizeNotification, NSWindow.didUpdateNotification, NSWindow.didExitFullScreenNotification] {
            watching.append(NotificationCenter.default.addObserver(forName: n, object: window, queue: nil, using: again))
        }
        place()
    }
    isolated deinit { watching.forEach(NotificationCenter.default.removeObserver) }

    private var buttons: [NSButton] { [.closeButton, .miniaturizeButton, .zoomButton].compactMap { window?.standardWindowButton($0) } }
    private var bar: NSView? { buttons.first?.superview }

    /// Full screen has its own title bar, which stays as macOS draws it.
    func place() {
        guard !placing, let window, !window.styleMask.contains(.fullScreen), let bar, let box = bar.superview else { return }
        placing = true; defer { placing = false }
        let tall = Self.first.y * 2, place = NSRect(x: 0, y: window.frame.height - tall, width: window.frame.width, height: tall)
        var moved = false
        if box.frame != place { box.frame = place; moved = true }
        let all = buttons
        guard all.count == 3 else { return }
        // The system's own spacing, whatever it is on this version of macOS.
        let step = max(20, all[1].frame.minX - all[0].frame.minX)
        for (i, b) in all.enumerated() {
            let to = NSPoint(x: Self.first.x - b.frame.width / 2 + CGFloat(i) * step, y: (bar.bounds.height - b.frame.height) / 2)
            if b.frame.origin != to { b.setFrameOrigin(to); moved = true }
        }
        if moved { bar.updateTrackingAreas() }
    }
}
