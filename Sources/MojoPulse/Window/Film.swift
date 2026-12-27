#if DEBUG
import AppKit
import AVFoundation
import CoreImage
import SwiftUI

/// Films the real app, off screen and with made-up data, for the website.
/// A scene is a script: it moves a pointer, really clicks, and moves the camera.
@MainActor enum Film {
    nonisolated static let on = CommandLine.arguments.contains("--film")
    static func run(folder: String, names: [String]) -> Never {
        let app = NSApplication.shared; app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            // A new, empty database: nothing on film comes from this Mac's own history.
            let file = folder + "/film.sqlite3"; for e in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: file + e) }
            let s = await PagePreview.services(folder: folder, database: file)
            for name in names { await FilmScenes.play(name, folder, s) }
            exit(0)
        }
        app.run(); exit(0)
    }
}

/// Looks and behaves as the window in front, though nobody can see it.
final class FilmWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    override var canBecomeKey: Bool { true }
    /// Off the displays, yet drawn like a window in full view: charts that nobody
    /// can see stand still.
    override var occlusionState: NSWindow.OcclusionState { .visible }
    /// Shown far away from every display, so it never flashes up on someone's screen.
    func hideAway() { alphaValue = 0; orderFrontRegardless(); setFrameOrigin(NSPoint(x: -30000, y: -30000)); alphaValue = 1 }
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
    @objc(_hasActiveAppearance) func activeLook() -> Bool { true }
    @objc(_hasActiveControls) func activeControls() -> Bool { true }
}

@MainActor final class FilmSet {
    typealias Snap = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    private static let snap = unsafeBitCast(dlsym(dlopen(nil, RTLD_NOW), "CGWindowListCreateImage"), to: Optional<Snap>.self)

    private var buttons: WindowButtons?
    /// Width over height of the film. A phone film shows a tall part of the window.
    private let shape: Double
    let window: FilmWindow, size: CGSize, output: CGSize
    private let backdrop: CIColor, context = CIContext(options: [.cacheIntermediates: false])
    private var writer: AVAssetWriter?, input: AVAssetWriterInput?, pixels: AVAssetWriterInputPixelBufferAdaptor?, timer: DispatchSourceTimer?
    private var start = 0.0, last = -1
    private struct Glide<T> { var from: T, to: T, at = 0.0, time = 0.0 }
    private var pointer: Glide<CGPoint>, camera: Glide<CGRect>, press = -9.0, shown = false, shownAt = -9.0
    private let arrow: CIImage

    init(_ view: some View, size: CGSize, width: Double = 1920, backdrop: NSColor = NSColor(srgbRed: 0.027, green: 0.043, blue: 0.078, alpha: 1), dark: Bool = true, bare: Bool = false, shape: Double? = nil) {
        self.size = size; self.shape = shape ?? size.width / size.height; output = CGSize(width: width, height: (width / self.shape / 2).rounded() * 2); self.backdrop = CIColor(color: backdrop) ?? .black
        window = FilmWindow(contentRect: NSRect(x: -30000, y: -30000, width: size.width, height: size.height), styleMask: bare ? .borderless : [.titled, .closable, .miniaturizable, .fullSizeContentView, .resizable], backing: .buffered, defer: false)
        if !bare { window.titlebarAppearsTransparent = true; window.titleVisibility = .hidden }
        window.isReleasedWhenClosed = false; window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: view); host.sizingOptions = []; window.contentView = host; window.setContentSize(size); window.hideAway()
        pointer = Glide(from: CGPoint(x: size.width * 0.62, y: size.height * 1.05), to: CGPoint(x: size.width * 0.62, y: size.height * 1.05)); camera = Glide(from: CGRect(origin: .zero, size: size), to: CGRect(origin: .zero, size: size))
        // The Mac's own arrow, drawn large so it stays sharp when the camera is close.
        let c = NSCursor.arrow, s = c.image.size, k = 4.0
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(s.width * k), pixelsHigh: Int(s.height * k), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = s; NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep); c.image.draw(in: NSRect(origin: .zero, size: s)); NSGraphicsContext.restoreGraphicsState()
        // The tip at zero, one point to a unit.
        arrow = CIImage(bitmapImageRep: rep)!.transformed(by: CGAffineTransform(scaleX: 1 / k, y: 1 / k)).transformed(by: CGAffineTransform(translationX: -c.hotSpot.x, y: c.hotSpot.y - s.height))
        if !bare { lights() }
    }

    /// macOS grays the window buttons of an app that is not in front, so they
    /// are colored in, where and as large as the real ones.
    private func lights() {
        buttons = WindowButtons(window); guard let host = window.contentView else { return }
        for (b, c) in zip([NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { window.standardWindowButton($0) }, [0xff5f57, 0xfebc2e, 0x28c840]) {
            let r = b.convert(b.bounds, to: nil), d = min(r.width, r.height), v = NSView(frame: NSRect(x: r.midX - d / 2, y: host.isFlipped ? size.height - r.midY - d / 2 : r.midY - d / 2, width: d, height: d))
            v.wantsLayer = true; v.layer?.cornerRadius = d / 2; v.layer?.backgroundColor = CGColor(srgbRed: Double(c >> 16) / 255, green: Double(c >> 8 & 255) / 255, blue: Double(c & 255) / 255, alpha: 1)
            host.addSubview(v); b.alphaValue = 0
        }
    }

    // MARK: Script

    var now: Double { CACurrentMediaTime() }
    func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    func point(_ x: Double, _ y: Double, _ time: Double = 0.8) async {
        if !shown { shown = true; shownAt = now }
        pointer = Glide(from: ease(pointer, mix), to: CGPoint(x: x, y: y), at: now, time: time); await wait(time)
        send(.mouseMoved)
    }
    /// A real click, unless `pretend`: some buttons do things a film should not.
    func click(pretend: Bool = false) async {
        press = now; if pretend { await wait(0.12); return }
        send(.leftMouseDown); await wait(0.09); send(.leftMouseUp)
    }
    /// Scrolls what is under the pointer, the way two fingers would.
    func scroll(_ dy: Double, _ time: Double = 0.9) async {
        func find(_ v: NSView) -> NSScrollView? { for x in v.subviews.reversed() { if let f = find(x) { return f } }; if let s = v as? NSScrollView, (s.documentView?.frame.height ?? 0) > s.contentSize.height + 20 { return s }; return nil }
        guard let host = window.contentView, let s = find(host) else { print("nothing to scroll"); return }
        let from = s.contentView.bounds.origin.y, most = (s.documentView?.frame.height ?? 0) - s.contentSize.height, to = min(max(0, from + dy), most), t = now
        while now - t < time { let u = (now - t) / time, e = 1 - pow(1 - u, 3); s.contentView.scroll(to: NSPoint(x: 0, y: from + (to - from) * e)); s.reflectScrolledClipView(s.contentView); await wait(1 / 90) }
    }
    func hide() { shown = false; shownAt = now }
    func look(_ r: CGRect? = nil, _ time: Double = 1.3) {
        var r = r ?? CGRect(origin: .zero, size: size); let a = shape
        if r.width / r.height > a { let h = r.width / a; r = CGRect(x: r.minX, y: r.midY - h / 2, width: r.width, height: h) } else { let w = r.height * a; r = CGRect(x: r.midX - w / 2, y: r.minY, width: w, height: r.height) }
        if r.width >= size.width || r.height > size.height { r.size = size.width / size.height > a ? CGSize(width: size.height * a, height: size.height) : size }
        r.origin.x = min(max(0, r.minX), size.width - r.width); r.origin.y = min(max(0, r.minY), size.height - r.height)
        camera = Glide(from: ease(camera, mix), to: r, at: now, time: time)
    }
    private func send(_ t: NSEvent.EventType) {
        let p = NSPoint(x: pointer.to.x, y: size.height - pointer.to.y)
        if let e = NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: t == .mouseMoved ? 0 : 1, pressure: t == .leftMouseDown ? 1 : 0) { window.sendEvent(e) }
    }
    private func ease<T>(_ g: Glide<T>, _ mix: (T, T, Double) -> T) -> T { let u = g.time <= 0 ? 1 : min(1, max(0, (now - g.at) / g.time)); return mix(g.from, g.to, u * u * u * (u * (u * 6 - 15) + 10)) }
    private func mix(_ a: CGPoint, _ b: CGPoint, _ u: Double) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * u, y: a.y + (b.y - a.y) * u) }
    private func mix(_ a: CGRect, _ b: CGRect, _ u: Double) -> CGRect { CGRect(x: a.minX + (b.minX - a.minX) * u, y: a.minY + (b.minY - a.minY) * u, width: a.width + (b.width - a.width) * u, height: a.height + (b.height - a.height) * u) }

    // MARK: Picture

    private func frame() -> CIImage? {
        guard let g = Self.snap?(.null, 8, UInt32(window.windowNumber), 1 | 8)?.takeRetainedValue() else { return nil }
        let px = Double(g.width) / size.width; var i = CIImage(cgImage: g); let p = ease(pointer, mix), v = min(1, (now - shownAt) / 0.25), alpha = shown ? v : 1 - v
        if alpha > 0 {
            let dip = 1 - 0.14 * exp(-pow((now - press - 0.06) / 0.07, 2)), k = px * 1.35 * dip
            let a = arrow.transformed(by: CGAffineTransform(scaleX: k, y: k)).transformed(by: CGAffineTransform(translationX: p.x * px, y: (size.height - p.y) * px))
            i = (alpha < 1 ? a.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: alpha)]) : a).composited(over: i)
        }
        let c = ease(camera, mix), k = output.width / (c.width * px)
        return i.transformed(by: CGAffineTransform(translationX: -c.minX * px, y: -(size.height - c.maxY) * px)).applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: k, kCIInputAspectRatioKey: 1])
            .composited(over: CIImage(color: backdrop)).cropped(to: CGRect(origin: .zero, size: output))
    }
    /// The window as it is now, with its round corners.
    func still(_ file: String) {
        guard let g = Self.snap?(.null, 8, UInt32(window.windowNumber), 1 | 8)?.takeRetainedValue() else { return }
        try? NSBitmapImageRep(cgImage: g).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file)); print(file, g.width, g.height)
    }

    func roll(_ file: String) {
        let url = URL(fileURLWithPath: file); try? FileManager.default.removeItem(at: url)
        guard let w = try? AVAssetWriter(outputURL: url, fileType: .mov) else { return }
        let i = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: Int(output.width), AVVideoHeightKey: Int(output.height), AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 60_000_000, AVVideoExpectedSourceFrameRateKey: 60]]); i.expectsMediaDataInRealTime = true
        pixels = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: i, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: Int(output.width), kCVPixelBufferHeightKey as String: Int(output.height), kCVPixelBufferMetalCompatibilityKey as String: true])
        w.add(i); w.startWriting(); w.startSession(atSourceTime: .zero); writer = w; input = i; start = now; last = -1
        let t = DispatchSource.makeTimerSource(queue: .main); t.schedule(deadline: .now(), repeating: 1 / 120.0, leeway: .nanoseconds(0)); t.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.shoot() } }; t.resume(); timer = t
    }
    private func shoot() {
        let n = Int((now - start) * 60); guard n > last, let input, input.isReadyForMoreMediaData, let pool = pixels?.pixelBufferPool, let i = frame() else { return }
        var b: CVPixelBuffer?; CVPixelBufferPoolCreatePixelBuffer(nil, pool, &b); guard let b else { return }
        context.render(i, to: b, bounds: CGRect(origin: .zero, size: output), colorSpace: CGColorSpace(name: CGColorSpace.sRGB)); taken += 1; last = n
        pixels?.append(b, withPresentationTime: CMTime(value: CMTimeValue(n), timescale: 60))
    }
    private var taken = 0
    func cut() async {
        timer?.cancel(); timer = nil; input?.markAsFinished(); let length = now - start; await writer?.finishWriting()
        print(writer?.outputURL.path ?? "", "\(taken) pictures in \(String(format: "%.1f", length)) s", writer?.error.map { "\($0)" } ?? ""); taken = 0; writer = nil
    }
}
#endif
