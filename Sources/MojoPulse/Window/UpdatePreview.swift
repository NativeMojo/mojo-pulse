#if DEBUG
import Foundation

/// Pulse's own update in every state, for drawing.
@MainActor enum UpdatePreviews {
    static let version = PulseVersion(name: "2.2.0", build: "999", bytes: 21_384_419, news: ["Pulse tells you about its own updates right in the menu.", "It can update itself while you are away, if you turn that on.", "Small fixes."])

    private static func at(_ h: Int, _ m: Int) -> Date { Calendar.current.date(bySettingHour: h, minute: m, second: 0, of: Date())! }

    /// `itself`, `now`, `get`, `install`, `test`, `offline`, `download`, `room`, `signed`, `failed`, `checking`, `newest`, `nocheck`; anything else is "ready".
    static func show(_ state: String, _ u: Updater) {
        var v = version; v.found = at(9, 12)
        var log = UpdateLog(found: v, askFrom: .distantPast), phase = UpdatePhase.idle, check = UpdateCheck.idle
        func done(_ itself: Bool) { log = UpdateLog(done: UpdateDone(before: "2.1.0", now: v, at: itself ? at(3, 10) : Date(), seconds: 4, byItself: itself)) }
        switch state {
        case "none": log = UpdateLog()
        case "itself": done(true)
        case "now": done(false)
        case "get": phase = .getting(8_100_000, of: v.bytes)
        case "install": phase = .installing
        case "test": phase = .waiting
        case "offline": phase = .failed(.noInternet)
        case "download": phase = .failed(.download)
        case "room": phase = .failed(.noRoom)
        case "signed": phase = .failed(.notSigned)
        case "failed": phase = .failed(.notReplaced)
        case "checking": log = UpdateLog(); check = .checking
        case "newest": log = UpdateLog(); check = .newest
        case "nocheck": log = UpdateLog(); check = .failed(offline: true)
        default: break
        }
        u.preview(phase, check, log, itself: state == "itself")
    }
}
#endif
