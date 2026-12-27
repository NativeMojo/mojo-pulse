import CoreBluetooth
import Foundation

/// What one Bluetooth signal says about whoever sent it.
enum AirRules {
    /// A tracker that is away from its owner, by the frames each maker sends:
    /// Apple's long offline frame, the shared standard for unwanted trackers, and
    /// Google's frame in protection mode.
    static func isLostTracker(maker: Data?, services: [String: Data]) -> Bool {
        if let m = maker, m.count >= 20, m[m.startIndex] == 0x4C, m[m.startIndex + 1] == 0x00, m[m.startIndex + 2] == 0x12 {
            // The same frame comes from an iPad asleep in a bag and from AirPods in
            // their case. Only an AirTag, or a tag made to work like one, counts,
            // and only when its owner was not near it a moment ago.
            let state = m[m.startIndex + 4], type = state & 0x30
            return (type == 0x10 || type == 0x20) && state & 0x04 == 0
        }
        // The last bit of the second byte says "my owner is near".
        if let s = services["FCB2"], s.count >= 2, s[s.startIndex + 1] & 1 == 0 { return true }
        if let s = services["FEAA"], let f = s.first, f == 0x41 { return true }
        return false
    }

    /// Glasses that can film. They look like any other glasses.
    static let glasses: [UInt16: String] = [0x01AB: "Meta", 0x058E: "Meta", 0x0D53: "Ray-Ban", 0x03C2: "Snap"]

    /// A frame that makes a phone or a PC show a pop-up: Apple's pairing and nearby
    /// actions, Microsoft's quick pairing, and Google's.
    static func makesPopup(maker: Data?, services: [String: Data]) -> Bool {
        if services["FE2C"] != nil { return true }
        guard let m = maker, m.count >= 3 else { return false }
        let a = m[m.startIndex], b = m[m.startIndex + 1], c = m[m.startIndex + 2]
        return (a == 0x4C && b == 0 && (c == 0x07 || c == 0x0F)) || (a == 0x06 && b == 0 && c == 0x03)
    }

    /// One heard in a short listen: who, how strong, and whether it asks for a pop-up.
    struct Heard: Equatable, Sendable { var id: String, strength: Double, popup: Bool }

    /// Many senders at once that are all equally loud are one radio pretending.
    static func isFlood(_ all: [Heard]) -> Bool {
        let p = all.filter(\.popup); guard p.count >= 30 else { return false }
        let mean = p.map(\.strength).reduce(0, +) / Double(p.count), spread = (p.map { ($0.strength - mean) * ($0.strength - mean) }.reduce(0, +) / Double(p.count)).squareRoot()
        return spread < 7
    }

    /// 0 for barely there, 1 for right beside this Mac.
    static func height(_ strength: Double) -> Double { min(1, max(0, (strength + 95) / 60)) }

    /// The same, with one quarter for each of the four words: far, further away, same room, arm's reach.
    static func nearness(_ strength: Double) -> Double {
        let p: [(Double, Double)] = [(-100, 0), (-80, 0.25), (-65, 0.5), (-50, 0.75), (-35, 1)]
        guard strength > p[0].0 else { return 0 }; guard let i = p.firstIndex(where: { strength <= $0.0 }) else { return 1 }
        return p[i - 1].1 + (p[i].1 - p[i - 1].1) * (strength - p[i - 1].0) / (p[i].0 - p[i - 1].0)
    }

    /// What a paired device is able to do, from the class it reports and its name.
    static func paired(name: String, major: UInt32, minor: UInt32, speaks: Bool = false) -> (kind: DeviceKind, types: Bool, points: Bool) {
        let n = name.lowercased(), typing = ["keyboard", "keys", "keypad"].contains { n.contains($0) }, pointing = ["mouse", "trackpad", "trackball"].contains { n.contains($0) }
        switch major {
        case 1: return (.mac, false, false)
        case 2: return (.phone, false, false)
        case 3: return (.router, false, false)
        case 4: return ([1, 2, 6].contains(minor) || n.contains("pods") || n.contains("buds") ? .buds : [9, 14, 15].contains(minor) || n.contains("tv") ? .tv : .speaker, false, false)
        case 5: return (.keyboard, minor & 0x10 != 0 || typing, minor & 0x20 != 0 || pointing)
        case 7: return (.watch, false, false)
        default:
            if typing || pointing { return (.keyboard, typing, pointing) }
            return (DeviceKind.guess(name: name, model: nil, services: [], maker: nil, hidden: false, gateway: false), false, false)
        }
    }
}
