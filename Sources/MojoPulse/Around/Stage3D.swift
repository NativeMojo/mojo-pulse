import SwiftUI

/// The camera of a live 3D view. `at` turns a point in the room into a point on
/// the screen, with how near it is and how large things are there.
struct Lens {
    struct Spot { var p: CGPoint, near: Double, size: Double }
    var yaw = 0.0, pitch = 0.47, center = CGPoint.zero, scale = 255.0, distance = 5.2
    func at(_ x: Double, _ y: Double, _ z: Double) -> Spot {
        let c = cos(yaw), s = sin(yaw), p = cos(pitch), q = sin(pitch), X = x * c + z * s, Z = -x * s + z * c, Y = y * p - Z * q, D = y * q + Z * p, k = distance / (distance - D)
        return Spot(p: CGPoint(x: center.x + X * scale * k, y: center.y - Y * scale * k), near: D, size: k)
    }
}

/// The colors of the live views. They stay dark in the light look too.
enum Beam3D {
    static let aqua = StageTone(0x5df0d8), edge = StageTone(0x83f6e0), ice = StageTone(0x74b6ff), lilac = StageTone(0xbf9ef9), amber = StageTone(0xffb072), red = StageTone(0xff7d8c), gray = StageTone(0x6f8aa0), pale = StageTone(0x9db8cc), dot = StageTone(0xb9d6ea)
}

func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
func smooth(_ a: Double, _ b: Double, _ v: Double) -> Double { smooth((v - a) / (b - a)) }

/// Small pictures of devices from twelve angles, and one large one of each.
@MainActor enum DevicePictures {
    private static var strips: [String: [Image]] = [:], large: [String: Image] = [:]

    private static func cut(_ name: String, across: Int, down: Int) -> [Image] {
        if let s = strips[name] { return s }
        guard let cg = Halo.picture(name, in: "Around")?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return [] }
        let w = cg.width / across, h = cg.height / down
        let all = (0..<across * down).compactMap { i -> Image? in
            // Its own small picture, so the whole strip does not stay in memory.
            guard let part = cg.cropping(to: CGRect(x: i % across * w, y: i / across * h, width: w, height: h)), let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            c.draw(part, in: CGRect(x: 0, y: 0, width: w, height: h)); return c.makeImage().map { Image(decorative: $0, scale: 2) }
        }
        strips[name] = all; return all
    }
    static func device(_ name: String) -> [Image] { let d = cut(name, across: 12, down: 1); return d.isEmpty && name.hasSuffix("_w") ? cut("unknown_w", across: 12, down: 1) : d }
    static func mac(asleep: Bool) -> [Image] { cut(asleep ? "mac-asleep" : "mac", across: 6, down: 2) }
    static func large(_ name: String) -> Image? {
        if let i = large[name] { return i }
        guard let i = Halo.picture("\(name)-large", in: "Around") ?? Halo.picture("unknown\(name.hasSuffix("_w") ? "_w" : "")-large", in: "Around") else { return nil }
        let p = Image(nsImage: i); large[name] = p; return p
    }
    /// A calm picture of a device, warm when it needs a look.
    static func name(_ k: DeviceKind, warm: Bool = false) -> String {
        let n = k == .mac ? "mac2" : k.rawValue
        return warm ? (["unknown", "tracker", "camera", "keyboard", "phone"].contains(n) ? n : "unknown") + "_w" : n
    }
}

/// A round spot of light, made once for each color.
@MainActor enum Glow3D {
    private static var made: [String: Image] = [:]
    static func image(_ t: StageTone, core: Bool) -> Image {
        let k = "\(t.r)|\(t.g)|\(t.b)|\(core)"; if let i = made[k] { return i }
        let n = 64, space = CGColorSpace(name: CGColorSpace.sRGB)!, c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        func color(_ a: Double) -> CGColor { CGColor(colorSpace: space, components: [t.r, t.g, t.b, a])! }
        let white = CGColor(colorSpace: space, components: [1, 1, 1, 0.93])!, stops: [(CGColor, CGFloat)] = core ? [(white, 0), (color(1), 0.14), (color(0.235), 0.45), (color(0), 1)] : [(color(0.8), 0), (color(0.235), 0.45), (color(0), 1)]
        c.drawRadialGradient(CGGradient(colorsSpace: space, colors: stops.map(\.0) as CFArray, locations: stops.map(\.1))!, startCenter: CGPoint(x: 32, y: 32), startRadius: 0, endCenter: CGPoint(x: 32, y: 32), endRadius: 32, options: [])
        let i = Image(decorative: c.makeImage()!, scale: 1); made[k] = i; return i
    }
}

/// Draws one frame. `light` adds up, as light does; `plain` covers.
@MainActor struct Brush {
    var plain: GraphicsContext, light: GraphicsContext
    let lens: Lens, size: CGSize, time: Double
    private var glows: [String: GraphicsContext.ResolvedImage] = [:]

    init(_ c: GraphicsContext, _ lens: Lens, _ size: CGSize, _ time: Double) { plain = c; light = c; light.blendMode = .plusLighter; self.lens = lens; self.size = size; self.time = time }

    mutating func spark(_ t: StageTone, _ p: CGPoint, _ r: Double, _ a: Double = 1, core: Bool = true, over: Bool = false) {
        guard a > 0.01, r > 0.2 else { return }
        let k = "\(t.r)|\(t.g)|\(t.b)|\(core)"
        let g = glows[k] ?? plain.resolve(Glow3D.image(t, core: core)); glows[k] = g
        var c = over ? plain : light; c.opacity = min(1, a); c.draw(g, in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
    }

    func ring(_ r: Double, y: Double = 0, x: Double = 0, z: Double = 0, points n: Int = 72) -> Path {
        var p = Path(); for i in 0...n { let a = Double(i) / Double(n) * 2 * .pi, s = lens.at(x + cos(a) * r, y, z + sin(a) * r).p; i == 0 ? p.move(to: s) : p.addLine(to: s) }; return p
    }
    func glow(_ p: Path, _ t: StageTone, _ a: Double, _ w: Double = 1) { light.stroke(p, with: .color(t.color.opacity(min(1, max(0, a)))), style: StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round)) }

    /// Which of the twelve angles to show: it follows the camera, and sways a little.
    func turn(_ n: Double = 0, sway: Bool = true) -> Double { 5 - lens.yaw * 9 + (sway ? sin(time * 0.5 + n * 2.1) * 1.6 : 0) }

    func picture(_ all: [Image], _ f: Double, _ p: CGPoint, _ s: Double, _ a: Double = 1) {
        guard !all.isEmpty else { return }
        let f = min(Double(all.count - 1), max(0, f)), i = Int(f), u = f - Double(i), box = CGRect(x: p.x - s / 2, y: p.y - s / 2, width: s, height: s)
        var c = plain; c.opacity = a; c.draw(all[i], in: box)
        if u > 0.02, i + 1 < all.count { c.opacity = a * u; c.draw(all[i + 1], in: box) }
    }
    func mac(asleep: Bool, _ p: CGPoint, _ s: Double) { picture(DevicePictures.mac(asleep: asleep), turn(sway: false), p, s) }

    mutating func platform(_ x: Double, _ z: Double, _ r: Double, _ t: StageTone, _ on: Double = 1, cone: Double = 0) {
        let p = lens.at(x, 0, z), inner = ring(r, x: x, z: z)
        light.fill(inner, with: .color(t.color.opacity(0.16 * on))); glow(inner, t, 0.85 * on, 1.3); glow(ring(r * 1.38, x: x, z: z), t, 0.28 * on)
        if cone > 0 {
            let top = lens.at(x, cone, z).p, w = (lens.at(x + r * 0.5, 0, z).p.x - lens.at(x - r * 0.5, 0, z).p.x) * 0.95
            var c = Path(); c.move(to: CGPoint(x: p.p.x - w * 0.5, y: p.p.y)); c.addLine(to: CGPoint(x: p.p.x - w * 1.05, y: top.y)); c.addLine(to: CGPoint(x: p.p.x + w * 1.05, y: top.y)); c.addLine(to: CGPoint(x: p.p.x + w * 0.5, y: p.p.y)); c.closeSubpath()
            light.fill(c, with: .linearGradient(Gradient(colors: [t.color.opacity(0.3 * on), t.color.opacity(0)]), startPoint: CGPoint(x: 0, y: p.p.y), endPoint: CGPoint(x: 0, y: top.y)))
        }
        spark(t, p.p, r * lens.scale * 0.55 * p.size, 0.5 * on, core: false)
    }

    /// Rings that spread from something the user should look at.
    func call(_ x: Double, _ z: Double, _ t: StageTone) {
        for k in [0.0, 0.5] { let u = (time * 0.4 + k).truncatingRemainder(dividingBy: 1); glow(ring(0.1 + u * 0.17, x: x, z: z), t, 1 - u, 1.6) }
    }

    /// Threads of light, with sparks for the data that really moves.
    mutating func beam(_ P: [CGPoint], _ t: StageTone, back: StageTone, width w: Double, sparks: Int, speed: Double, size: Double, seed: Double) {
        let n = P.count - 1; guard n > 0 else { return }
        var line = Path(); line.addLines(P); glow(line, t, 0.07, w * 5); glow(line, t, 0.16, w * 2)
        for m in 0..<3 {
            var p = Path()
            for (i, q) in P.enumerated() { let u = Double(i) / Double(n), y = q.y + sin(u * 13 + Double(m) * 2.1 - time * 2.4) * sin(u * .pi) * 3.2; i == 0 ? p.move(to: CGPoint(x: q.x, y: y)) : p.addLine(to: CGPoint(x: q.x, y: y)) }
            glow(p, t, 0.62, 0.9)
        }
        for i in 0..<sparks {
            let home = i % 2 == 0, u = (Double(i) * 0.618 + seed * 0.31 + time * speed).truncatingRemainder(dividingBy: 1)
            for e in 0..<6 {
                let q = u - Double(e) * 0.014; if q < 0 { break }
                let f = (home ? 1 - q : q) * Double(n), a = Int(f), b = min(a + 1, n), r = f - Double(a)
                spark(home ? back : t, CGPoint(x: mix(P[a].x, P[b].x, r), y: mix(P[a].y, P[b].y, r)), size * (1 - Double(e) * 0.13), 1 - Double(e) * 0.17)
            }
        }
    }

    func sky(_ inner: UInt32 = 0x0e2a3a, _ middle: UInt32 = 0x081725) {
        plain.fill(Path(CGRect(origin: .zero, size: size)), with: .radialGradient(Gradient(stops: [.init(color: PK.hex(inner), location: 0), .init(color: PK.hex(middle), location: 0.5), .init(color: PK.hex(0x050c15), location: 1)]), center: lens.center, startRadius: 10, endRadius: size.width * 0.62))
        NetStars.draw(&plainCopy, CGRect(origin: .zero, size: size))
    }
    private var plainCopy: GraphicsContext { get { plain } nonmutating set { _ = newValue } }

    /// A name with a dark edge, so it reads on anything behind it.
    func label(_ p: CGPoint, _ a: String, _ b: String = "", tone: Color = AIStage.ink, tone2: Color = PK.hex(0xb7c8da), check: Bool = false, opacity: Double = 1) {
        guard let i = Label3D.image(a, b, tone, tone2, check: check) else { return }
        var c = plain; c.opacity = opacity; c.draw(i.image, in: CGRect(x: p.x - i.size.width / 2, y: p.y - 14, width: i.size.width, height: i.size.height))
    }
}

/// Names are drawn once and kept, because the views draw many times a second.
@MainActor enum Label3D {
    private static var made: [String: (image: Image, size: CGSize)] = [:]
    static func image(_ a: String, _ b: String, _ tone: Color, _ tone2: Color, check: Bool = false) -> (image: Image, size: CGSize)? {
        let k = "\(a)\u{1}\(b)\u{1}\(tone)\u{1}\(tone2)\(check)"; if let i = made[k] { return i }
        if made.count > 240 { made = [:] }
        func line(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: Color) -> (NSAttributedString, NSAttributedString) {
            let p = NSMutableParagraphStyle(); p.alignment = .center; let font = NSFont.systemFont(ofSize: size, weight: weight), dark = NSColor(PK.hex(0x040b13))
            return (NSAttributedString(string: s, attributes: [.font: font, .paragraphStyle: p, .strokeColor: dark, .strokeWidth: 400 / size, .foregroundColor: dark]), NSAttributedString(string: s, attributes: [.font: font, .paragraphStyle: p, .foregroundColor: NSColor(color)]))
        }
        let one = line(clip(a), 12.5, .semibold, tone), two = b.isEmpty ? nil : line(clip(b), 12, .regular, tone2)
        let w = ceil(max(one.1.size().width, (two?.1.size().width ?? 0) + (check ? 18 : 0))) + 10, size = CGSize(width: w, height: two == nil ? 22 : 37), scale = 2.0
        guard let c = CGContext(data: nil, width: Int(w * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.scaleBy(x: scale, y: scale); c.translateBy(x: 0, y: size.height); c.scaleBy(x: 1, y: -1); c.setLineJoin(.round)
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
        for (l, y) in [(one, 2.0)] + (two.map { [($0, 17.5)] } ?? []) { for t in [l.0, l.1] { t.draw(in: CGRect(x: check && y > 2 ? 8 : 0, y: y, width: w, height: 18)) } }
        if check, let t = two?.1 {
            // A small check mark before the second line.
            let x = w / 2 + 8 - t.size().width / 2 - 10, y = 25.5; c.setFillColor(NSColor(PK.hex(0x5df0d8)).cgColor); c.fillEllipse(in: CGRect(x: x - 6.2, y: y - 6.2, width: 12.4, height: 12.4))
            c.setStrokeColor(NSColor(PK.hex(0x062320)).cgColor); c.setLineWidth(1.7); c.setLineCap(.round); c.move(to: CGPoint(x: x - 2.7, y: y + 0.2)); c.addLine(to: CGPoint(x: x - 0.7, y: y + 2.2)); c.addLine(to: CGPoint(x: x + 2.8, y: y - 2)); c.strokePath()
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let cg = c.makeImage() else { return nil }
        let i = (Image(decorative: cg, scale: scale), size); made[k] = i; return i
    }
    private static func clip(_ s: String) -> String { s.count > 26 ? s.prefix(24).trimmingCharacters(in: .whitespaces) + "\u{2026}" : s }
}

/// A live view that turns when it is dragged, swings back by itself, and tells
/// which device was clicked. It stands still when nobody can see it.
struct Stage3D<S: Scene3D, Menu: View>: View {
    let scene: S; let label: String; var moving = true
    var pick: ((String) -> Void)?
    /// What a right click on somebody offers.
    @ViewBuilder var menu: (String) -> Menu
    init(scene: S, label: String, moving: Bool = true, pick: ((String) -> Void)? = nil, @ViewBuilder menu: @escaping (String) -> Menu) { self.scene = scene; self.label = label; self.moving = moving; self.pick = pick; self.menu = menu }
    @State private var under: String?
    @State private var born = Date()
    @State private var drag = 0.0
    @State private var held: (at: Double, x: CGFloat)?
    @State private var released = Date.distantPast
    @State private var pointing = false
    @State private var shown = true
    @Environment(\.accessibilityReduceMotion) private var still
    private var stopped: Bool { still || PageDrawing.on || !moving || !shown || ProcessInfo.processInfo.isLowPowerModeEnabled }

    private func time(_ d: Date) -> Double { still || PageDrawing.on ? 6.2 : 6.2 + d.timeIntervalSince(born) }
    private func yaw(_ d: Date) -> Double {
        let t = time(d), swing = sin((t - 6.2) * 0.22) * 0.11
        return scene.yaw + swing + (held != nil || still ? drag : drag * pow(0.6, max(0, d.timeIntervalSince(released))))
    }

    var body: some View {
        GeometryReader { g in
            TimelineView(.animation(minimumInterval: 1 / PageDrawing.rate, paused: stopped)) { t in
                Canvas { c, size in
                    var b = Brush(c, scene.lens(size, yaw: yaw(t.date)), size, time(t.date)); scene.draw(&b)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { p in
                var on = false
                if case .active(let at) = p, pick != nil { let id = hit(at, g.size); on = id != nil; if id != under { under = id } }
                if on != pointing { pointing = on; on ? NSCursor.pointingHand.push() : NSCursor.pop() }
            }
            .gesture(DragGesture(minimumDistance: 4).onChanged { v in
                if held == nil { drag = yaw(Date()) - scene.yaw - sin((time(Date()) - 6.2) * 0.22) * 0.11; held = (drag, v.startLocation.x) }
                if let h = held { drag = h.at + (v.location.x - h.x) * 0.006 }
            }.onEnded { _ in held = nil; released = Date() })
            .simultaneousGesture(SpatialTapGesture().onEnded { v in if let id = hit(v.location, g.size) { pick?(id) } })
            .contextMenu { if let under { menu(under) } }
        }
        .background(AIStage.out)
        .onDisappear { if pointing { NSCursor.pop(); pointing = false } }
        .background(WindowSeen { shown = $0 })
        .accessibilityElement().accessibilityLabel(label)
        .accessibilityChildren { ForEach(Array(scene.spoken.enumerated()), id: \.offset) { _, d in
            if pick != nil, !d.id.isEmpty { Button("\(d.name), \(d.sub)") { pick?(d.id) } } else { Text("\(d.name), \(d.sub)") }
        } }
    }

    private func hit(_ p: CGPoint, _ size: CGSize) -> String? {
        let now = Date(), l = scene.lens(size, yaw: yaw(now))
        return scene.targets(l, time(now)).filter { $0.box.contains(p) }.min { hypot($0.box.midX - p.x, $0.box.midY - p.y) < hypot($1.box.midX - p.x, $1.box.midY - p.y) }?.id
    }
}

extension Stage3D where Menu == EmptyView {
    init(scene: S, label: String, moving: Bool = true, pick: ((String) -> Void)? = nil) { self.init(scene: scene, label: label, moving: moving, pick: pick) { _ in EmptyView() } }
}

extension EnvironmentValues {
    /// Whether any of the window can be seen. What moves stands still while nobody can.
    @Entry var isSeen = true
}

/// Goes to and fro, or round, for as long as someone can see it.
struct Endless: ViewModifier {
    let animation: Animation, moves: Bool; @Binding var on: Bool
    @Environment(\.isSeen) private var seen
    func body(content: Content) -> some View {
        content.onChange(of: moves && seen, initial: true) { _, go in
            if go { withAnimation(animation) { on = true } } else if on { withAnimation(.linear(duration: 0.1)) { on = false } }
        }
    }
}

extension View {
    func endless(_ a: Animation, _ on: Binding<Bool>, moves: Bool) -> some View { modifier(Endless(animation: a, moves: moves, on: on)) }
    /// Up and down, the way pictures float.
    func floats(_ on: Binding<Bool>, moves: Bool) -> some View { endless(.easeInOut(duration: 2.5).repeatForever(autoreverses: true), on, moves: moves) }
}

/// Says when the window is covered or put away, so nothing is drawn for nobody.
struct WindowSeen: NSViewRepresentable {
    let change: (Bool) -> Void
    final class Seen: NSView {
        var change: (Bool) -> Void = { _ in }, watch: NSObjectProtocol?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let watch { NotificationCenter.default.removeObserver(watch) }; watch = nil
            guard let window else { return }
            watch = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.tell() } }
        }
        func tell() { if let window { change(window.occlusionState.contains(.visible)) } }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> Seen { let v = Seen(); v.change = change; return v }
    func updateNSView(_ v: Seen, context: Context) { v.change = change }
    static func dismantleNSView(_ v: Seen, coordinator: ()) { if let w = v.watch { NotificationCenter.default.removeObserver(w); v.watch = nil } }
}
