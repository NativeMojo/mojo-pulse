import AppKit
import SwiftUI

/// One widget on the screen: a small panel in front of every window. It never
/// takes the keyboard, and the app someone is working in stays the active one.
@MainActor final class PinWindow {
    let kind: PinKind
    private let center: PinCenter, look = PinLook(), panel: PinPanel
    private(set) var size = CGSize(width: 282, height: 248)
    private var watching: NSObjectProtocol?

    init(_ kind: PinKind, center: PinCenter) {
        self.kind = kind; self.center = center
        panel = PinPanel(title: kind.title)
        let host = PinHost(rootView: AnyView(PinView(kind: kind, look: look, top: center.top, network: center.network, acts: center.acts(kind)) { [weak self] s in self?.fit(s) }))
        host.sizingOptions = []; host.over = { [weak self] o in self?.point(o) }
        panel.contentView = host
        panel.dropped = { [weak self] in self?.dropped() }; panel.menuFor = { [weak self] in self?.options() }
        watching = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: panel, queue: .main) { [weak center] _ in MainActor.assumeIsolated { center?.read() } }
    }
    func close() { if let w = watching { NotificationCenter.default.removeObserver(w) }; watching = nil; panel.orderOut(nil); panel.contentView = nil }

    /// Hidden behind nothing it can be, but it can be on another Space.
    var isSeen: Bool { panel.isVisible && panel.occlusionState.contains(.visible) }
    private var state: PinState { center.states[kind] ?? PinState() }

    func take(_ s: PinState) {
        if look.strip != s.strip { look.strip = s.strip }
        panel.collectionBehavior = Self.behavior(s)
        fade(); place()
        if !panel.isVisible { panel.orderFrontRegardless() }
    }
    static func behavior(_ s: PinState) -> NSWindow.CollectionBehavior { [.canJoinAllSpaces, .stationary, .ignoresCycle, s.overFullScreen ? .fullScreenAuxiliary : .fullScreenNone] }

    private func fit(_ s: CGSize) { guard s.width > 20, s.height > 20, s != size else { return }; size = s; place() }
    /// Where it was put, on the screen it was put on, or the main one when that
    /// is not connected.
    func place() {
        guard !panel.isDragging else { return }
        let spot = state.spot ?? PinSpot()
        guard let s = NSScreen.screens.first(where: { $0.pinName == spot.screen }) ?? NSScreen.screens.first else { return }
        let f = spot.frame(size, on: s.visibleFrame); if panel.frame != f { panel.setFrame(f, display: true); panel.invalidateShadow() }
    }
    private func dropped() {
        let f = panel.frame, s = NSScreen.screens.max { a, b in a.frame.intersection(f).area < b.frame.intersection(f).area }
        guard let s else { return }
        center.set(kind) { $0.spot = PinSpot(f, on: s.visibleFrame, screen: s.pinName) }; place()
    }

    private func point(_ over: Bool) { if look.over != over { look.over = over }; fade() }
    private func fade() {
        let to: CGFloat = state.seeThrough && !look.over ? 0.45 : 1; guard panel.alphaValue != to else { return }
        NSAnimationContext.runAnimationGroup { c in c.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.18; panel.animator().alphaValue = to }
    }

    #if DEBUG
    var shown: PinPanel { panel }
    #endif

    // MARK: Options

    func options() -> NSMenu { Self.options(state) { [weak center, kind] act in center?.perform(act, kind) } }
    func showOptions() {
        guard let v = panel.contentView else { return }
        let y: CGFloat = look.strip ? 34 : 38
        options().popUp(positioning: nil, at: NSPoint(x: 98, y: v.isFlipped ? y : v.bounds.height - y), in: v)
    }
    enum Option: CaseIterable { case card, strip, seeThrough, overFullScreen, open, unpin }
    static func options(_ s: PinState, act: @escaping @MainActor (Option) -> Void) -> NSMenu {
        let m = NSMenu(); m.autoenablesItems = false
        func add(_ t: String, _ o: Option, _ on: Bool = false) { let a = PinMenuAct { act(o) }, i = NSMenuItem(title: t, action: #selector(PinMenuAct.run), keyEquivalent: ""); i.target = a; i.representedObject = a; i.state = on ? .on : .off; m.addItem(i) }
        add("Card", .card, !s.strip); add("Strip", .strip, s.strip); m.addItem(.separator())
        add("See-through when I am not using it", .seeThrough, s.seeThrough); add("Also over full-screen apps", .overFullScreen, s.overFullScreen); m.addItem(.separator())
        add("Open in Pulse", .open); add("Unpin", .unpin)
        return m
    }
}

extension PinCenter {
    func perform(_ o: PinWindow.Option, _ k: PinKind) {
        switch o {
        case .card: set(k) { $0.strip = false }
        case .strip: set(k) { $0.strip = true }
        case .seeThrough: set(k) { $0.seeThrough.toggle() }
        case .overFullScreen: set(k) { $0.overFullScreen.toggle() }
        case .open: acts(k).open()
        case .unpin: set(k) { $0.on = false }
        }
    }
}

/// What one item of the menu does.
@MainActor final class PinMenuAct: NSObject {
    private let act: () -> Void
    init(_ act: @escaping () -> Void) { self.act = act }
    @objc func run() { act() }
}

/// Can be moved from anywhere on it, also from a row that can be clicked.
final class PinPanel: NSPanel {
    var dropped: () -> Void = {}, menuFor: () -> NSMenu? = { nil }
    private var grabbed: (mouse: NSPoint, frame: NSRect)?
    private(set) var isDragging = false

    init(title: String) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 282, height: 248), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        self.title = title; isReleasedWhenClosed = false; level = .floating; hidesOnDeactivate = false; becomesKeyOnlyIfNeeded = true; isFloatingPanel = true
        isOpaque = false; backgroundColor = .clear; hasShadow = true; isExcludedFromWindowsMenu = true; allowsToolTipsWhenApplicationIsInactive = true; animationBehavior = .utilityWindow
        setAccessibilitySubrole(.floatingWindow)
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ e: NSEvent) {
        switch e.type {
        case .rightMouseDown: menu(e)
        case .leftMouseDown where e.modifierFlags.contains(.control): menu(e)
        case .leftMouseDown: grabbed = (convertPoint(toScreen: e.locationInWindow), frame); super.sendEvent(e)
        case .leftMouseDragged:
            guard let g = grabbed else { return super.sendEvent(e) }
            let at = convertPoint(toScreen: e.locationInWindow), d = CGVector(dx: at.x - g.mouse.x, dy: at.y - g.mouse.y)
            if !isDragging {
                guard hypot(d.dx, d.dy) > 4 else { return }
                isDragging = true
                // What was pressed is let go outside, so it does nothing.
                if let up = NSEvent.mouseEvent(with: .leftMouseUp, location: NSPoint(x: -4000, y: -4000), modifierFlags: [], timestamp: e.timestamp, windowNumber: windowNumber, context: nil, eventNumber: e.eventNumber, clickCount: 1, pressure: 0) { super.sendEvent(up) }
            }
            setFrameOrigin(NSPoint(x: g.frame.minX + d.dx, y: g.frame.minY + d.dy))
        case .leftMouseUp:
            grabbed = nil
            if isDragging { isDragging = false; dropped() } else { super.sendEvent(e) }
        default: super.sendEvent(e)
        }
    }
    private func menu(_ e: NSEvent) { if let m = menuFor(), let v = contentView { NSMenu.popUpContextMenu(m, with: e, for: v) } }
}

/// Takes the first click, and knows when the pointer is over it while another
/// app is active.
final class PinHost: NSHostingView<AnyView> {
    var over: (Bool) -> Void = { _ in }
    private var area: NSTrackingArea?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let a = area { removeTrackingArea(a) }
        let a = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self); addTrackingArea(a); area = a
    }
    override func mouseEntered(with e: NSEvent) { super.mouseEntered(with: e); if e.trackingArea === area { over(true) } }
    override func mouseExited(with e: NSEvent) { super.mouseExited(with: e); if e.trackingArea === area { over(false) } }
}

extension CGRect { fileprivate var area: CGFloat { isNull ? 0 : width * height } }
extension NSScreen {
    /// The same for one screen every time it is connected.
    var pinName: String {
        guard let n = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID, let u = CGDisplayCreateUUIDFromDisplayID(n)?.takeRetainedValue() else { return localizedName }
        return CFUUIDCreateString(nil, u) as String? ?? localizedName
    }
}
