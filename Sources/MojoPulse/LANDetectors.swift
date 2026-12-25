import Foundation

/// Surfaces one card per device that just appeared on the current network.
/// Quiet by design: `.watch`/`.network` means it shows in the events panel but
/// does NOT fire a notification — it's an awareness signal, not an alarm. The
/// per-item signature lets the user "Always ignore this" a single device.
@MainActor
final class NewDeviceDetector: MultiDetector {
    let id = "network.lan.newDevice"
    private let settings: Settings
    init(settings: Settings) { self.settings = settings }

    func evaluateAll(signals: Signals) -> [Incident] {
        // Off by default: the inventory and gateway-MAC alarm run on lanWatch
        // alone; new-device cards are a separate, noisier opt-in.
        guard settings.lanWatchEnabled, settings.lanNewDeviceAlertsEnabled else { return [] }
        let ssidLabel = signals.lan.ssid ?? "this network"
        let ssidKey = signals.lan.networkKey
        return signals.lan.newDevices.map { d in
            Incident(
                category: .network,
                severity: .watch,
                detectorID: id,
                templateKey: "network.lan.newDevice",
                context: [
                    "who": d.label,
                    "ip": d.ip,
                    "mac": d.mac,
                    "ssid": ssidLabel,
                    "kind": d.kind.rawValue
                ],
                signature: "lan:new:\(ssidKey):\(d.id)",
                startedAt: d.firstSeen
            )
        }
    }
}

/// Fires when the router's hardware address changes on a known network. Red only
/// with proof: a device that was already here now answers for the router too. A
/// new address from the same maker is another box of the same mesh, and says
/// nothing; any other change is worth a calm look.
@MainActor
final class GatewayMACDetector: Detector {
    let id = "network.lan.gatewayMAC"
    private let settings: Settings
    init(settings: Settings) { self.settings = settings }

    func evaluate(signals: Signals) -> Incident? {
        guard settings.lanWatchEnabled,
              let nowMAC = signals.lan.gatewayMAC,
              let priorMAC = signals.lan.priorGatewayMAC,
              nowMAC != priorMAC else { return nil }
        // Mesh points hand the router's address to each other all day.
        if Self.sameMaker(nowMAC, priorMAC) { return nil }
        let proof = Self.takenOver(signals.lan)
        let ssidLabel = signals.lan.ssid ?? "this network"
        let ssidKey = signals.lan.networkKey
        return Incident(
            category: .security,
            severity: proof ? .issue : .watch,
            detectorID: id,
            templateKey: "network.lan.gatewayMAC",
            context: [
                "ssid": ssidLabel,
                "old": priorMAC,
                "new": nowMAC,
                "gatewayIP": signals.lan.gatewayIP ?? "?"
            ],
            signature: "lan:gwmac:\(ssidKey)",
            startedAt: signals.timestamp
        )
    }

    /// Another device's address and the router's now lead to the same hardware.
    /// Three or more is guest Wi-Fi that answers for everyone.
    static func takenOver(_ lan: LANSnapshot) -> Bool {
        let same = lan.devices.filter { !$0.isGateway && $0.mac == lan.gatewayMAC }
        return !same.isEmpty && same.count < 3
    }

    /// The first half of a hardware address names its maker. Mesh points and
    /// guest networks flip one bit of it for their extra addresses.
    static func sameMaker(_ a: String, _ b: String) -> Bool {
        func maker(_ mac: String) -> [Int] {
            var o = mac.split(separator: ":").prefix(3).compactMap { Int($0, radix: 16) }
            if !o.isEmpty { o[0] &= ~0x02 }
            return o
        }
        if maker(a) == maker(b) { return true }
        let v = [a, b].map { OUILookup.vendor(forMAC: $0, kind: ARPCollector.classify($0)) }
        return v[0] != nil && v[0] == v[1]
    }
}
