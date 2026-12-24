import AppKit
import Testing
@testable import MojoPulse

/// The Halo look and the MyMaestro cards: the decisions, not the pixels.
@Suite @MainActor struct HaloTests {
    // MARK: MyMaestro

    @Test func cardOffersWhatThisMacCanUse() {
        #expect(MyMaestro.offer(installed: false, appleSilicon: true) == .get)
        #expect(MyMaestro.offer(installed: false, appleSilicon: false) == .web)
        #expect(MyMaestro.offer(installed: true, appleSilicon: true) == .open)
        #expect(MyMaestro.offer(installed: true, appleSilicon: false) == .open)
    }

    @Test func lineShowsOnlyToPeopleItCanHelp() {
        #expect(MyMaestro.showsLine(ais: 2, installed: false, closed: false))
        #expect(!MyMaestro.showsLine(ais: 1, installed: false, closed: false))
        #expect(!MyMaestro.showsLine(ais: 0, installed: false, closed: false))
        #expect(!MyMaestro.showsLine(ais: 5, installed: true, closed: false))
        #expect(!MyMaestro.showsLine(ais: 5, installed: false, closed: true))
    }

    @Test func linksAreSecureAndCarryNothingAboutTheUser() {
        for url in [MyMaestro.download, MyMaestro.web, MyMaestro.intro] {
            #expect(url.scheme == "https" && url.host() == "maestromojo.com" && url.query() == nil)
        }
    }

    // MARK: Movement

    @Test func holdsStillUnlessTheWindowIsInUse() {
        #expect(HaloStage.moves(key: true, reduceMotion: false, lowPower: false))
        #expect(!HaloStage.moves(key: false, reduceMotion: false, lowPower: false))
        #expect(!HaloStage.moves(key: true, reduceMotion: true, lowPower: false))
        #expect(!HaloStage.moves(key: true, reduceMotion: false, lowPower: true))
    }

    // MARK: Drawing

    @Test func wavesMeetTheMiddleAtFreeEndsAndStayInside() {
        let whole = Halo.Wave(), bank = Halo.Wave(shape: .bank, amplitude: 0.92)
        for j in 0..<Halo.Wave.strands {
            #expect(abs(whole.height(0, strand: j, in: 46) - 23) < 0.01 && abs(whole.height(1, strand: j, in: 46) - 23) < 0.01)
            #expect(abs(bank.height(0, strand: j, in: 124) - 62) < 0.01)
            for i in 0...200 {
                #expect((0...46).contains(whole.height(Double(i) / 200, strand: j, in: 46)))
                #expect((0...124).contains(bank.height(Double(i) / 200, strand: j, in: 124)))
            }
        }
    }

    @Test func waveLayersAreDrawnAtTheScreensScale() throws {
        for layer in 0..<4 {
            let image = try #require(Halo.Wave().image(layer: layer, size: CGSize(width: 200, height: 46), scale: 2, dark: true))
            #expect(image.width == 400 && image.height == 92)
        }
        #expect(Halo.Wave().image(layer: 0, size: .zero, scale: 2, dark: true) == nil)
    }

    @Test func cardLightRunsAtOneAngleOnEveryShape() {
        let square = HaloSurface.line(135, in: CGSize(width: 100, height: 100))
        #expect(abs(square.from.x) < 0.001 && abs(square.from.y) < 0.001 && abs(square.to.x - 1) < 0.001 && abs(square.to.y - 1) < 0.001)
        // On a wide card the light still comes from the top, not the left side.
        let wide = HaloSurface.line(155, in: CGSize(width: 860, height: 120)), dx = (wide.to.x - wide.from.x) * 860, dy = (wide.to.y - wide.from.y) * 120
        #expect(abs(atan2(dx, -dy) * 180 / .pi - 155) < 0.01)
        _ = HaloSurface.line(155, in: .zero)
    }

    @Test func picturesShipWithTheApp() throws {
        let make = try String(contentsOfFile: "Makefile", encoding: .utf8)
        for name in ["HaloRingDark", "HaloRingLight", "MyMaestro"] {
            #expect(FileManager.default.fileExists(atPath: "Resources/\(name).webp"))
            #expect(make.contains("Resources/\(name).webp"))
        }
        #expect(Halo.ringDark != nil && Halo.ringLight != nil && MyMaestro.icon != nil)
    }

    /// The menu and the window are one app: the menu has no colors of its own.
    @Test func menuSharesTheWindowsLook() throws {
        for file in ["HomeMenu", "HomeKit"] {
            let menu = try String(contentsOfFile: "Sources/MojoPulse/Window/\(file).swift", encoding: .utf8)
            #expect(menu.range(of: #"\bHK[A-Z.]"#, options: .regularExpression) == nil, "\(file) still uses the old menu colors")
        }
    }

    /// macOS moves these back on every resize and title change.
    @Test func windowButtonsStayInTheSidePanel() {
        let w = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 1120, height: 780), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.titleVisibility = .hidden; w.titlebarAppearsTransparent = true
        let held = WindowButtons(w)
        func check(_ when: Comment) {
            var last = CGPoint.zero
            for (i, k) in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].enumerated() {
                guard let b = w.standardWindowButton(k) else { Issue.record("no button"); return }
                let f = b.convert(b.bounds, to: nil), at = CGPoint(x: f.midX, y: w.frame.height - f.midY)
                #expect(abs(at.y - WindowButtons.first.y) < 0.6, when)
                if i == 0 { #expect(abs(at.x - WindowButtons.first.x) < 0.6, when) } else { #expect((18...26).contains(at.x - last.x), when) }
                #expect(w.contentView?.superview?.hitTest(NSPoint(x: f.midX, y: f.midY)) === b, when)
                last = at
            }
        }
        check("at first")
        for size in [NSSize(width: 860, height: 600), NSSize(width: 1400, height: 1100)] { w.setContentSize(size); w.layoutIfNeeded(); w.update(); check("after a resize") }
        w.title = "Another title"; w.layoutIfNeeded(); w.update(); check("after a new title")
        w.appearance = NSAppearance(named: .darkAqua); w.layoutIfNeeded(); w.update(); check("after a new look")
        _ = held
    }
}
