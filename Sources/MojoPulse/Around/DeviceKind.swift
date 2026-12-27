import Foundation

/// What a device most likely is, from what it says about itself. Only used to
/// pick a picture and a word, never to decide whether it is safe.
enum DeviceKind: String, Codable, Sendable, CaseIterable {
    case phone, tablet, mac, tv, speaker, printer, router, camera, console, watch, nas, buds, keyboard, tracker, plug, lamp, gadget, unknown

    /// The word under a device that has no better one.
    var word: String {
        switch self {
        case .phone: "Phone"; case .tablet: "Tablet"; case .mac: "Computer"; case .tv: "TV"; case .speaker: "Speaker"; case .printer: "Printer"; case .router: "Router"; case .camera: "Camera"
        case .console: "Game console"; case .watch: "Watch"; case .nas: "Storage"; case .buds: "Headphones"; case .keyboard: "Keyboard"; case .tracker: "Tracker"; case .plug: "Smart plug"; case .lamp: "Lamp"; case .gadget, .unknown: ""
        }
    }

    static func guess(name: String?, model: String?, services: [String], maker: String?, hidden: Bool, gateway: Bool) -> DeviceKind {
        if gateway { return .router }
        let m = (model ?? "").lowercased(), n = (name ?? "").lowercased(), v = (maker ?? "").lowercased()
        for (word, kind) in models where m.hasPrefix(word) { return kind }
        let words = Set(n.split { !$0.isLetter && !$0.isNumber }.map(String.init))
        for (word, kind) in names where word.contains(" ") || word.count > 4 ? n.contains(word) : words.contains(word) { return kind }
        if services.contains("Printer") { return .printer }
        for (word, kind) in makers where v.contains(word) { return kind }
        // An Echo gives no name of its own, but it plays Spotify.
        if services.contains("Sonos") || v.contains("amazon") && services.contains("Spotify") { return .speaker }
        if services.contains("Chromecast") { return .tv }
        // Only the maker of its chip is known, and that chip is in a thousand things.
        if ChipMakers.isChip(maker) { return .gadget }
        // Phones and tablets hide their address. Few other things do.
        return hidden ? .phone : .unknown
    }

    private static let models: [(String, DeviceKind)] = [("appletv", .tv), ("audioaccessory", .speaker), ("iphone", .phone), ("ipad", .tablet), ("watch", .watch), ("mac", .mac), ("imac", .mac), ("bravia", .tv), ("roku", .tv), ("sonos", .speaker)]
    private static let names: [(String, DeviceKind)] = [
        ("iphone", .phone), ("pixel", .phone), ("galaxy s", .phone), ("ipad", .tablet), ("tablet", .tablet), ("galaxy tab", .tablet), ("macbook", .mac), ("imac", .mac), ("mac mini", .mac), ("mac studio", .mac), ("laptop", .mac), ("desktop", .mac), ("pc", .mac),
        ("apple tv", .tv), ("roku", .tv), ("bravia", .tv), ("chromecast", .tv), ("fire tv", .tv), ("tv", .tv), ("homepod", .speaker), ("sonos", .speaker), ("echo", .speaker), ("speaker", .speaker), ("soundbar", .speaker),
        ("printer", .printer), ("laserjet", .printer), ("officejet", .printer), ("epson", .printer), ("playstation", .console), ("ps4", .console), ("ps5", .console), ("xbox", .console), ("nintendo", .console),
        ("doorbell", .camera), ("camera", .camera), ("cam", .camera), ("diskstation", .nas), ("synology", .nas), ("qnap", .nas), ("nas", .nas), ("watch", .watch), ("airpods", .buds), ("buds", .buds), ("headphones", .buds), ("keyboard", .keyboard), ("mouse", .keyboard), ("trackpad", .keyboard),
        ("plug", .plug), ("outlet", .plug), ("lamp", .lamp), ("bulb", .lamp),
    ]
    private static let makers: [(String, DeviceKind)] = [
        ("sonos", .speaker), ("bose", .speaker), ("harman", .speaker), ("roku", .tv), ("vizio", .tv), ("tcl", .tv), ("hisense", .tv), ("nintendo", .console), ("sony interactive", .console), ("canon", .printer), ("epson", .printer), ("brother", .printer), ("lexmark", .printer), ("kyocera", .printer),
        ("synology", .nas), ("qnap", .nas), ("eero", .router), ("ubiquiti", .router), ("ruckus", .router), ("aruba", .router),
    ] + CameraMakers.all.map { ($0, .camera) }
}

/// Makers of the small Wi-Fi chips inside plugs, lamps, sensors, and things people build themselves.
enum ChipMakers {
    static let all = ["espressif", "tuya", "beken", "bouffalo", "ai-thinker", "ai thinker"]
    static func isChip(_ maker: String?) -> Bool { let v = (maker ?? "").lowercased(); return !v.isEmpty && all.contains { v.contains($0) } }
}

/// Makers of cameras that sit on a network. Only names that sell little else.
enum CameraMakers {
    static let all = ["hikvision", "dahua", "ezviz", "ring llc", "wyze", "blink by amazon", "uniview", "imilab", "axis communications", "arlo tech", "amcrest", "zmodo", "vivotek", "verkada", "swann comm", "xiaoyi", "reolink", "night owl", "mobotix", "lorex", "hanwha vision", "geovision", "bosch security", "avigilon", "foscam"]
    static func isCamera(_ maker: String?) -> Bool { let v = (maker ?? "").lowercased(); return !v.isEmpty && all.contains { v.contains($0) } }
}

/// Company names as people say them: "Hangzhou Hikvision Digital Technology Co. Ltd." is "Hikvision".
enum MakerName {
    private static let brands = ["Hikvision", "Dahua", "Ezviz", "Uniview", "Imilab", "Xiaoyi", "Reolink", "Synology", "QNAP", "Sonos", "Roku", "Nintendo", "TP-Link", "Netgear", "Ubiquiti", "eero", "Espressif", "Tuya", "Philips", "Signify", "Samsung", "Xiaomi", "Huawei", "Google", "Amazon", "Apple", "Microsoft", "Intel", "Sony", "Canon", "Epson", "Brother", "Bose", "Dell", "Lenovo", "ASUS", "Cisco", "Raspberry Pi", "Withings", "Garmin", "Ring", "Wyze", "Arlo", "Nest", "Ecobee", "iRobot", "Dyson", "Hisense", "Vizio", "TCL"]
    private static let endings: Set<String> = ["inc", "llc", "ltd", "co", "corp", "corporation", "gmbh", "ag", "ab", "bv", "limited", "company", "technologies", "technology", "electronics", "international", "group", "systems", "coltd", "pte", "pty"]

    static func short(_ s: String?) -> String? {
        guard let s, !s.isEmpty else { return nil }
        let low = s.lowercased()
        if low.hasPrefix("hewlett") || low.hasPrefix("hp inc") { return "HP" }
        if low.hasPrefix("lg electronics") || low.hasPrefix("lg innotek") { return "LG" }
        let words = low.split { !$0.isLetter && !$0.isNumber && $0 != "-" }.map(String.init)
        if let b = brands.first(where: { b in let k = b.lowercased(); return k.contains(" ") ? low.contains(k) : words.contains(k) || (k == "asus" && words.contains { $0.hasPrefix("asustek") }) }) { return b }
        var w = s.split(separator: " ").map(String.init)
        while w.count > 1, let last = w.last, endings.contains(last.lowercased().filter(\.isLetter)) { w.removeLast() }
        return w.prefix(3).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: ",. "))
    }
}
