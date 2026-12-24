import AppKit
import SwiftUI

/// Tells people about MyMaestro, from the makers of Pulse: a card at the end of
/// Settings, and one line on AI activity that can be closed for good. Never in
/// alerts or the menu. Pulse sends nothing; the buttons only open the browser
/// or the app.
enum MyMaestro {
    static let bundleID = "com.nativemojo.mymaestro"
    static let download = URL(string: "https://maestromojo.com/download/")!
    static let web = URL(string: "https://maestromojo.com/app/")!
    static let intro = URL(string: "https://maestromojo.com/films/#promo")!
    static let closedKey = "mymaestro.lineClosed"

    /// What the card offers on this Mac.
    enum Offer: Equatable { case get, web, open }

    /// The Mac app needs Apple silicon, so an Intel Mac gets the web app.
    static func offer(installed: Bool, appleSilicon: Bool) -> Offer { installed ? .open : appleSilicon ? .get : .web }

    /// The line shows to people who use more than one AI and don't have the app.
    static func showsLine(ais: Int, installed: Bool, closed: Bool) -> Bool { ais > 1 && !installed && !closed }

    @MainActor static var app: URL? {
        #if DEBUG
        if let fake = previewInstalled { return fake ? URL(fileURLWithPath: "/Applications/My Maestro.app") : nil }
        #endif
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }
    /// True on Apple silicon even when Pulse itself runs translated.
    static let appleSilicon: Bool = {
        var on: Int32 = 0, size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.optional.arm64", &on, &size, nil, 0) == 0 && on == 1
    }()
    @MainActor static let icon = Halo.picture("MyMaestro")

    @MainActor static func openApp() {
        guard let app else { return }
        NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
    }

    #if DEBUG
    @MainActor static var previewInstalled: Bool?, previewIntel = false
    #endif
}

private struct MaestroIcon: View {
    let size: CGFloat
    var body: some View {
        if let i = MyMaestro.icon { Image(nsImage: i).resizable().interpolation(.high).frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)).accessibilityHidden(true) }
    }
}

struct MyMaestroCard: View {
    @State private var offer = MyMaestro.Offer.get

    private var title: String { offer == .open ? "MyMaestro is on this Mac" : "People and AI, in sync" }
    private var text: String {
        switch offer {
        case .get: "Ask Mojo to put a team together. Bring your own AI, give everyone the same brief and decide what ships."
        case .web: "Ask Mojo to put a team together. The Mac app needs an M1 or later, so on this Mac it runs in your browser."
        case .open: "Ask Mojo what needs you today, or hand your team the next brief."
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            art.frame(width: 250)
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 9) { MaestroIcon(size: 24); Text("MyMaestro").font(.system(size: 13, weight: .semibold)) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 19, weight: .semibold)).kerning(-0.4).accessibilityAddTraits(.isHeader)
                    Text(text).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 500, alignment: .leading)
                }
                HStack(spacing: 10) {
                    switch offer {
                    case .get: go("Get MyMaestro", MyMaestro.download)
                    case .web: go("Open in browser", MyMaestro.web)
                    case .open: Button("Open MyMaestro") { MyMaestro.openApp() }.buttonStyle(.pkMain)
                    }
                    if offer != .open {
                        Button("Watch the intro") { NSWorkspace.shared.open(MyMaestro.intro) }.buttonStyle(.pk)
                        Text("Free to start. From the makers of Mojo Pulse.").font(.system(size: 12)).foregroundStyle(PK.ink2).lineLimit(2)
                    }
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 16).frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 148).fixedSize(horizontal: false, vertical: true).foregroundStyle(PK.ink).font(.system(size: 13)).haloSurface(18)
        .accessibilityElement(children: .contain).accessibilityLabel("MyMaestro")
        .onAppear(perform: look)
        // It may have been installed since.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in look() }
    }

    private func go(_ title: String, _ url: URL) -> some View {
        Button { NSWorkspace.shared.open(url) } label: { HStack(spacing: 6) { Text(title); Image(systemName: "arrow.up.right").font(.system(size: 9.5, weight: .semibold)).accessibilityHidden(true) } }.buttonStyle(.pkMain)
    }

    private func look() {
        var silicon = MyMaestro.appleSilicon
        #if DEBUG
        if MyMaestro.previewIntel { silicon = false }
        #endif
        offer = MyMaestro.offer(installed: MyMaestro.app != nil, appleSilicon: silicon)
    }

    /// Mojo's face in Halo's ring. It is night here in light and dark alike.
    private var art: some View {
        ZStack {
            EllipticalGradient(stops: [.init(color: PK.hex(0x0e3a50), location: 0), .init(color: PK.hex(0x071826), location: 0.62), .init(color: PK.hex(0x050f19), location: 1)], center: UnitPoint(x: 0.5, y: 0.6), startRadiusFraction: 0, endRadiusFraction: 0.85)
            HaloWave(wave: Halo.Wave(amplitude: 0.9)).frame(height: 70).padding(.horizontal, -20)
            HaloRing(128) { Halo.Face().fill(PK.hex(0xdff6ff)).frame(width: 46, height: 46) }
        }
        .clipped().environment(\.colorScheme, .dark).accessibilityHidden(true)
    }
}

/// One line on AI activity. Closing it is remembered.
struct MyMaestroLine: View {
    let ais: Int
    @AppStorage(MyMaestro.closedKey) private var closed = false
    @State private var installed = MyMaestro.app != nil
    var body: some View {
        if MyMaestro.showsLine(ais: ais, installed: installed, closed: closed) {
            HStack(spacing: 13) {
                MaestroIcon(size: 38)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Working with more than one AI?").font(.system(size: 13.5, weight: .semibold))
                    Text("MyMaestro gives them one brief, and you decide what ships.").font(.system(size: 12.5)).foregroundStyle(PK.ink2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button { NSWorkspace.shared.open(MyMaestro.download) } label: { HStack(spacing: 6) { Text("See MyMaestro"); Image(systemName: "arrow.up.right").font(.system(size: 9.5, weight: .semibold)).accessibilityHidden(true) } }.buttonStyle(.pk)
                Button { closed = true } label: { PKIcon("xmark", size: 11).foregroundStyle(PK.ink3).frame(width: 28, height: 28).contentShape(Rectangle()) }
                    .buttonStyle(.plain).help("Do not show this again").accessibilityLabel("Do not show this again")
            }
            .padding(EdgeInsets(top: 11, leading: 14, bottom: 11, trailing: 12)).foregroundStyle(PK.ink).haloSurface()
        }
    }
}
