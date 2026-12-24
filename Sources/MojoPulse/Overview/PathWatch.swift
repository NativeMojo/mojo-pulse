import Foundation
import IOKit
import SystemConfiguration

/// Watches every step to the internet while Network overview is open: a handful
/// of tiny questions every few seconds, and what the radio already knows.
@MainActor final class PathWatch: ObservableObject {
    @Published private(set) var live = PathLive()
    @Published private(set) var air: AirRead?
    @Published private(set) var cable: CableSpeed?
    @Published private(set) var router: String?
    @Published private(set) var link: String?
    /// What the router says while nothing beyond it answers.
    @Published private(set) var answer = NetworkReading.Router.unknown

    static let every = 4.0
    private var silent = 0

    /// Runs until the page closes or the network changes.
    func run(wifi: Bool, busy: @escaping @MainActor () -> Bool) async {
        live = PathLive(); air = nil; cable = nil; router = nil; link = nil; answer = .unknown; silent = 0
        guard !PageDrawing.on else { return }
        if wifi { air = await AirReader.read() }
        let gateway = await GatewayFinder.defaultGateway(); if Task.isCancelled { return }
        router = gateway?.ip
        if !wifi, let i = gateway?.interface { (cable, link) = await Task.detached { (CableSpeed.read(i), Self.name(of: i)) }.value }
        // Which address is the provider's first one. Asked once: it does not move.
        let edge = busy() ? nil : SpeedTestEngine.pickISPEdge(hops: await ICMPTrace.discover(to: "1.1.1.1", maxHops: 5), gatewayIP: gateway?.ip)?.ip
        var n = 0
        while !Task.isCancelled {
            if !busy() { await ask(gateway?.ip, edge) }
            n += 1; if wifi, n % 3 == 0 { air = await AirReader.read() }
            try? await Task.sleep(for: .seconds(Self.every))
        }
    }

    private func ask(_ gateway: String?, _ edge: String?) async {
        // The first question wakes the radio, so the second answer is the honest one.
        func once(_ host: String?) async -> Double? { guard let host else { return nil }; return await ICMPPinger.oneShot(host: host, count: 2, intervalMs: 120, timeoutMs: 1200).compactMap { $0 }.min() }
        let g = await once(gateway); async let p = once(edge), i = once("1.1.1.1")
        let r = PathLive.Round(at: Date(), router: g, provider: await p, internet: await i)
        guard !Task.isCancelled else { return }
        live.rounds = (live.rounds + [r]).suffix(200)
        silent = g == nil ? silent + 1 : 0
        if let g { answer = .answers(g) } else if gateway == nil || silent >= 2 { answer = .silent }
    }

    /// "USB 10/100/1000 LAN" for "en7".
    nonisolated static func name(of interface: String) -> String? {
        (SCNetworkInterfaceCopyAll() as? [SCNetworkInterface])?.first { SCNetworkInterfaceGetBSDName($0) as String? == interface }.flatMap { SCNetworkInterfaceGetLocalizedDisplayName($0) as String? }
    }
}

enum ThisMac {
    /// "MacBook Pro". Looked up once; it does not change.
    static let kind: String = {
        let e = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product"); defer { if e != 0 { IOObjectRelease(e) } }
        guard e != 0, let d = IORegistryEntryCreateCFProperty(e, "product-name" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data else { return "Your computer" }
        let s = String(decoding: d.prefix { $0 != 0 }, as: UTF8.self), short = s.split(separator: "(").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? s
        return short.isEmpty ? "Your computer" : short
    }()
}
