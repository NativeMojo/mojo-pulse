import AppKit
import SwiftUI

/// The Halo look for the Pulse window: My Maestro's waves, ring and light,
/// signed off 2026-12-23. The waves and the ring are drawn once into layers
/// and the window server moves them, so nothing here runs while you look at a
/// page. They stand still with Reduce Motion, in Low Power Mode, and whenever
/// the window is not the one in use.
enum Halo {
    /// One color for each group of settings, and for the waves.
    enum Hue {
        case aqua, ice, lilac, gold, rose
        var color: Color { PK.pair(values.light, values.dark) }
        fileprivate var values: (light: UInt32, dark: UInt32) {
            switch self {
            case .aqua: (0x00827c, 0x5df0d8); case .ice: (0x2670c0, 0x8abfff); case .lilac: (0x7752ad, 0xbf9ef9)
            case .gold: (0xac5624, 0xffbb83); case .rose: (0xb03a72, 0xff9fc0)
            }
        }
        fileprivate func cg(_ dark: Bool, _ alpha: CGFloat) -> CGColor {
            let v = dark ? values.dark : values.light
            return CGColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: alpha)
        }
    }

    /// The strands of a wave at one size, in four layers. Points are in a
    /// space that grows downward, like the design they come from.
    struct Wave: Equatable {
        /// `whole` tapers at both ends; `bank` grows toward the ring on its right.
        enum Shape { case whole, bank }
        var shape = Shape.whole, amplitude = 1.05, phase = 0.0, strong = false
        var hues: [Hue] = [.aqua, .ice, .lilac]
        static let strands = 28

        func height(_ x: Double, strand j: Int, in h: Double) -> Double {
            let u = Double(j) / Double(Self.strands - 1), s = shape == .whole ? sin(.pi * x) : sin(.pi * x / 2), tau = 2 * Double.pi
            let y = sin(tau * 2.25 * x + u * 3.7 + phase) * 14 + sin(tau * (4 + u * 0.75) * x - u * 2.35 + phase) * 6 - 7 * cos(4 * x + u - 1.7)
            return h / 2 + y * s * s * amplitude * h / 68
        }
        func line(_ j: Int) -> (width: CGFloat, alpha: CGFloat) {
            let main = j % 9 == 0
            return strong ? (main ? 1.6 : 0.9, main ? 0.95 : 0.3) : (main ? 1 : 0.7, main ? 0.7 : 0.2)
        }

        func image(layer: Int, size: CGSize, scale: CGFloat, dark: Bool) -> CGImage? {
            let w = Int(size.width * scale), h = Int(size.height * scale)
            guard w > 0, h > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            c.translateBy(x: 0, y: CGFloat(h)); c.scaleBy(x: scale, y: -scale); c.setLineJoin(.round)
            for j in stride(from: layer, to: Self.strands, by: 4) {
                let look = line(j), path = CGMutablePath()
                var x: CGFloat = 0
                while true {
                    let at = min(x, size.width), p = CGPoint(x: at, y: height(at / size.width, strand: j, in: size.height))
                    if x == 0 { path.move(to: p) } else { path.addLine(to: p) }
                    if at >= size.width { break }
                    x += 3
                }
                c.addPath(path); c.setLineWidth(look.width)
                c.setStrokeColor(CGColor(gray: 0, alpha: min(1, look.alpha * (dark ? 1 : 1.25)))); c.strokePath()
            }
            // Color the strands along their length, fading out at the free ends.
            let colors = [hues[0].cg(dark, 0), hues[0].cg(dark, 1), hues[1].cg(dark, 1), hues[2].cg(dark, 1), hues[2].cg(dark, 0)]
            guard let g = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: shape == .whole ? [0, 0.2, 0.52, 0.8, 1] : [0, 0.2, 0.52, 0.95, 1]) else { return nil }
            c.setBlendMode(.sourceIn)
            c.drawLinearGradient(g, start: .zero, end: CGPoint(x: size.width, y: 0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            return c.makeImage()
        }
    }

    /// Pictures shipped with the app. The second place is for drawing pages
    /// off screen, before there is an app around them.
    static func picture(_ name: String, in folder: String? = nil) -> NSImage? {
        if let url = Bundle.main.url(forResource: name, withExtension: "webp", subdirectory: folder) { return NSImage(contentsOf: url) }
        #if DEBUG
        return NSImage(contentsOf: URL(fileURLWithPath: "Resources/\(folder.map { $0 + "/" } ?? "")\(name).webp"))
        #else
        return nil
        #endif
    }
    @MainActor static let ringDark = picture("HaloRingDark"), ringLight = picture("HaloRingLight")

    /// The face of Mojo, My Maestro's assistant, as its website draws it.
    struct Face: Shape {
        func path(in r: CGRect) -> Path {
            let k = r.width / 120; var p = Path()
            for x in [-37.0, 15] { p.addRoundedRect(in: CGRect(x: r.midX + x * k, y: r.midY - 27 * k, width: 22 * k, height: 31 * k), cornerSize: CGSize(width: 8 * k, height: 8 * k)) }
            var smile = Path(); smile.move(to: CGPoint(x: r.midX - 17 * k, y: r.midY + 25 * k)); smile.addQuadCurve(to: CGPoint(x: r.midX + 17 * k, y: r.midY + 25 * k), control: CGPoint(x: r.midX, y: r.midY + 35 * k))
            p.addPath(smile.strokedPath(StrokeStyle(lineWidth: 3.6 * k, lineCap: .round)))
            return p
        }
    }
}

// MARK: - Moving layers

/// A view whose layers move without redrawing. Knows when to hold still.
class HaloStage: NSView {
    let stage = CALayer()
    private var drawn = "", watching: [NSObjectProtocol] = []
    private(set) var running = false
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func accessibilityRole() -> NSAccessibility.Role? { .unknown }
    override func isAccessibilityElement() -> Bool { false }

    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; layer?.masksToBounds = false; layer?.addSublayer(stage) }
    required init?(coder: NSCoder) { nil }

    /// Something that changes the picture: `render` runs again only then.
    var key: String { "" }
    func render(dark: Bool, scale: CGFloat) {}
    func animate() {}

    var isDark: Bool { effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }

    func refresh() {
        guard bounds.width > 1, bounds.height > 1 else { return }
        let scale = window?.backingScaleFactor ?? 2, now = "\(bounds.size) \(isDark) \(scale) \(key)"
        guard now != drawn else { return }
        drawn = now
        CATransaction.begin(); CATransaction.setDisableActions(true)
        stage.frame = bounds; render(dark: isDark, scale: scale)
        CATransaction.commit()
        running = false; stage.speed = 1; stage.timeOffset = 0; stage.beginTime = 0
        settle()
    }
    override func layout() { super.layout(); refresh() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); refresh() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); refresh() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        watching.forEach { NotificationCenter.default.removeObserver($0); NSWorkspace.shared.notificationCenter.removeObserver($0) }; watching = []
        guard let window else { return }
        let again: @Sendable (Notification) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.settle() } }
        for n in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] { watching.append(NotificationCenter.default.addObserver(forName: n, object: window, queue: .main, using: again)) }
        watching.append(NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main, using: again))
        watching.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main, using: again))
        refresh(); settle()
    }

    nonisolated static func moves(key: Bool, reduceMotion: Bool, lowPower: Bool) -> Bool { key && !reduceMotion && !lowPower }

    /// Starts or freezes the movement to match the moment.
    func settle() {
        let go = Self.moves(key: window?.isKeyWindow ?? false, reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
        guard go != running else { return }
        running = go
        if go {
            if stage.speed == 0 {   // carry on from where it froze
                let at = stage.timeOffset
                stage.speed = 1; stage.timeOffset = 0; stage.beginTime = 0
                stage.beginTime = stage.convertTime(CACurrentMediaTime(), from: nil) - at
            } else { animate() }
        } else {
            let at = stage.convertTime(CACurrentMediaTime(), from: nil)
            stage.speed = 0; stage.timeOffset = at
        }
    }

    /// Plenty for slow drifting, and half the work of a full frame rate.
    static let pace = CAFrameRateRange(minimum: 12, maximum: 30, preferred: 24)
}

struct HaloWave: NSViewRepresentable {
    var wave = Halo.Wave(), mirrored = false
    func makeNSView(context: Context) -> Stage { let v = Stage(frame: .zero); v.wave = wave; v.mirrored = mirrored; return v }
    func updateNSView(_ v: Stage, context: Context) { v.wave = wave; v.mirrored = mirrored; v.refresh() }

    final class Stage: HaloStage {
        var wave = Halo.Wave(), mirrored = false
        private let parts = (0..<4).map { _ in CALayer() }
        override var key: String { "\(wave) \(mirrored)" }
        override func render(dark: Bool, scale: CGFloat) {
            stage.sublayerTransform = mirrored ? CATransform3DMakeScale(-1, 1, 1) : CATransform3DIdentity
            for (i, p) in parts.enumerated() {
                if p.superlayer == nil { stage.addSublayer(p) }
                p.removeAllAnimations()
                p.bounds = CGRect(origin: .zero, size: bounds.size); p.position = CGPoint(x: bounds.midX, y: bounds.midY)
                // Where each layer rests when nothing moves, so they never line up into a mesh.
                let rest = [(-0.012, 0.86), (0.02, 1.02), (0.004, 1.1), (0.012, 0.94)][i]
                p.transform = CATransform3DScale(CATransform3DMakeTranslation(bounds.width * rest.0, 0, 0), 1, rest.1, 1)
                p.contentsScale = scale; p.contents = wave.image(layer: i, size: bounds.size, scale: scale, dark: dark)
            }
        }
        override func animate() {
            let long = [7, 7, 5.4, 6.3], ahead = [0, 3, 1.5, 4.1]
            for (i, p) in parts.enumerated() {
                func pose(_ x: CGFloat, _ y: CGFloat) -> NSValue { NSValue(caTransform3D: CATransform3DScale(CATransform3DMakeTranslation(bounds.width * x, 0, 0), 1, y, 1)) }
                let move = CAKeyframeAnimation(keyPath: "transform"), fade = CAKeyframeAnimation(keyPath: "opacity"), both = CAAnimationGroup()
                let poses = [pose(-0.025, 0.72), pose(0.005, 1.12), pose(0.03, 0.88)], fades = [0.8, 1, 0.9]
                move.values = i == 1 ? poses.reversed() : poses; fade.values = i == 1 ? fades.reversed() : fades
                move.keyTimes = [0, i == 1 ? 0.55 : 0.45, 1]; fade.keyTimes = move.keyTimes
                move.timingFunctions = [.init(name: .easeInEaseOut), .init(name: .easeInEaseOut)]; fade.timingFunctions = move.timingFunctions
                both.animations = [move, fade]; both.duration = long[i]; both.autoreverses = true; both.repeatCount = .infinity
                both.timeOffset = ahead[i]; both.isRemovedOnCompletion = false; both.preferredFrameRateRange = Self.pace
                p.add(both, forKey: "drift")
            }
        }
    }
}

/// Halo's ring with something in its lens. It turns only while Pulse works.
struct HaloRing<Lens: View>: View {
    let size: CGFloat; var turning = false
    @ViewBuilder var lens: Lens
    @Environment(\.colorScheme) private var look
    init(_ size: CGFloat, turning: Bool = false, @ViewBuilder lens: () -> Lens) { self.size = size; self.turning = turning; self.lens = lens() }
    var body: some View {
        ZStack {
            Picture(turning: turning).frame(width: size, height: size)
            lens.foregroundStyle(PK.pair(0x075974, 0xcbfffb)).shadow(color: look == .dark ? PK.hex(0x49efef).opacity(0.75) : .clear, radius: 5)
        }
        .frame(width: size, height: size).accessibilityHidden(true)
    }

    private struct Picture: NSViewRepresentable {
        let turning: Bool
        func makeNSView(context: Context) -> RingStage { let v = RingStage(frame: .zero); v.turning = turning; return v }
        func updateNSView(_ v: RingStage, context: Context) { v.turning = turning; v.refresh() }
    }
}

final class RingStage: HaloStage {
    var turning = false
    private let ring = CALayer()
    override var key: String { "\(turning)" }
    override func render(dark: Bool, scale: CGFloat) {
        if ring.superlayer == nil { stage.addSublayer(ring) }
        ring.removeAllAnimations()
        ring.bounds = CGRect(origin: .zero, size: bounds.size); ring.position = CGPoint(x: bounds.midX, y: bounds.midY)
        ring.contentsGravity = .resizeAspect; ring.minificationFilter = .trilinear
        ring.contents = (dark ? Halo.ringDark : Halo.ringLight)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }
    override func animate() {
        guard turning else { return }
        let a = CABasicAnimation(keyPath: "transform.rotation.z")
        a.fromValue = 0; a.toValue = 2 * Double.pi; a.duration = 9; a.repeatCount = .infinity; a.isRemovedOnCompletion = false; a.preferredFrameRateRange = Self.pace
        ring.add(a, forKey: "turn")
    }
}

// MARK: - Light behind the window

/// The field of light and fine dots behind every page.
struct HaloField: View {
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack(alignment: .topLeading) {
                PK.bg
                light(PK.ice, x: 0.92 * w, y: 0.04 * h, rx: 0.78 * w, ry: 0.81 * h)
                light(PK.sky, x: 0.4 * w, y: 0.22 * h, rx: 0.49 * w, ry: 0.64 * h)
                Canvas { c, size in
                    var y: CGFloat = 9.5
                    while y < min(420, size.height) {
                        var dots = Path(), x: CGFloat = 9.5
                        while x < size.width { dots.addEllipse(in: CGRect(x: x - 0.6, y: y - 0.6, width: 1.2, height: 1.2)); x += 19 }
                        c.fill(dots, with: .color(PK.grid.opacity(0.6 * (1 - y / 420)))); y += 19
                    }
                }
            }
            .frame(width: w, height: h, alignment: .topLeading).clipped()
        }
        .accessibilityHidden(true).allowsHitTesting(false)
    }
    private func light(_ c: Color, x: CGFloat, y: CGFloat, rx: CGFloat, ry: CGFloat) -> some View {
        EllipticalGradient(colors: [c, c.opacity(0)], center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
            .frame(width: rx * 2, height: ry * 2).offset(x: x - rx, y: y - ry)
    }
}

// MARK: - Surfaces

/// A raised panel: a little light in one corner and along two edges.
struct HaloSurface: ViewModifier {
    var radius: CGFloat = 16, fill = PK.card, hue: Color?
    @Environment(\.colorScheme) private var look
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous), edge = hue?.opacity(0.4) ?? PK.glow, dark = look == .dark
        content
            .background(GeometryReader { g in
                let line = Self.line(155, in: g.size)
                LinearGradient(stops: [.init(color: hue?.opacity(dark ? 0.07 : 0.055) ?? PK.tint, location: 0), .init(color: (hue ?? PK.sel).opacity(0), location: 0.34)], startPoint: line.from, endPoint: line.to)
            })
            .background(fill).clipShape(shape)
            .overlay(GeometryReader { g in
                let line = Self.line(145, in: g.size)
                shape.strokeBorder(LinearGradient(stops: [.init(color: edge, location: 0), .init(color: PK.line, location: 0.34), .init(color: PK.line, location: 0.78), .init(color: edge, location: 1)], startPoint: line.from, endPoint: line.to))
            }.allowsHitTesting(false))
            .background(shape.fill(fill).shadow(color: dark ? .black.opacity(0.4) : PK.hex(0x133457).opacity(0.16), radius: 9, y: 7))
    }

    /// A gradient at a true angle, corner to corner, whatever the panel's
    /// shape: 0 points up and 90 to the right, as in the design.
    nonisolated static func line(_ degrees: Double, in size: CGSize) -> (from: UnitPoint, to: UnitPoint) {
        guard size.width > 0, size.height > 0 else { return (.top, .bottom) }
        let a = degrees * .pi / 180, dx = sin(a), dy = -cos(a), half = (abs(size.width * dx) + abs(size.height * dy)) / 2
        let x = dx * half / size.width, y = dy * half / size.height
        return (UnitPoint(x: 0.5 - x, y: 0.5 - y), UnitPoint(x: 0.5 + x, y: 0.5 + y))
    }
}
extension View {
    func haloSurface(_ radius: CGFloat = 16, fill: Color = PK.card, hue: Color? = nil) -> some View { modifier(HaloSurface(radius: radius, fill: fill, hue: hue)) }
}

/// The highlight behind a chosen tab.
struct HaloChosen: View {
    var body: some View {
        Capsule(style: .circular).fill(PK.segOn).overlay(Capsule(style: .circular).fill(LinearGradient(colors: [PK.tint, PK.sel.opacity(0)], startPoint: .leading, endPoint: .trailing)))
            .overlay(Capsule(style: .circular).strokeBorder(PK.glow))
    }
}
