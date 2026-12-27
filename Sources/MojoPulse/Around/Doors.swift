import Foundation

/// What a scan can find, in words anybody can read. A "door" is a port.
enum Doors {
    struct Word: Equatable { var name: String, says: String, icon: String
        /// What it does, for a sentence such as "It prints, and it has a page with settings."
        var does = "" }

    static let page = Word(name: "A web page", says: "Many devices have one for their settings.", icon: "globe", does: "has a page with settings")

    static func word(_ port: Int) -> Word {
        switch port {
        case 22: Word(name: "Remote login", says: "Whoever has its password controls it.", icon: "keyboard", does: "lets others log in")
        case 23: Word(name: "Old remote login", says: "It has no protection. Others on the network can read along.", icon: "keyboard", does: "lets others log in the old way")
        case 5900: Word(name: "Screen sharing", says: "Whoever has its password sees and controls its screen.", icon: "rectangle.on.rectangle", does: "shares its screen")
        case 3389: Word(name: "Remote desktop", says: "Whoever has its password sees and controls its screen.", icon: "rectangle.on.rectangle", does: "shares its screen")
        case 5555: Word(name: "Developer access", says: "Meant for people who build Android apps. Whoever reaches it can control it.", icon: "wrench.and.screwdriver", does: "lets developers in")
        case 1080: Word(name: "A relay", says: "It passes on the internet traffic of others.", icon: "arrow.triangle.branch", does: "passes on traffic")
        case 139, 445, 548, 2049, 111: Word(name: "File sharing", says: "Others can open the files it shares.", icon: "folder", does: "shares files")
        case 21: Word(name: "File transfer", says: "An old way to pass on files, without protection.", icon: "folder", does: "passes on files")
        case 631, 9100, 515: Word(name: "Printing", says: "It takes pages to print.", icon: "printer", does: "prints")
        case 53: Word(name: "Website lookup", says: "It looks up websites for other devices. Routers do this.", icon: "book", does: "looks up websites for others")
        case 5009: Word(name: "AirPort settings", says: "Older Apple routers use it.", icon: "wifi", does: "is an older Apple router")
        case 7000: Word(name: "AirPlay", says: "It plays sound and video from Apple devices.", icon: "airplayvideo", does: "plays sound and video from Apple devices")
        case 8008, 8009: Word(name: "Google Cast", says: "It plays sound and video from phones.", icon: "tv", does: "plays sound and video from phones")
        case 6466, 6467: Word(name: "Android TV remote", says: "A phone can be its remote control.", icon: "tv", does: "takes a phone as its remote control")
        case 62078: Word(name: "iPhone and iPad sync", says: "Only iPhones and iPads have it, to sync with a computer.", icon: "iphone", does: "syncs the way iPhones and iPads do")
        case 32400, 32469: Word(name: "Plex", says: "It plays films and music it has stored.", icon: "play.rectangle", does: "plays films it has stored")
        case 8096, 8920: Word(name: "Media library", says: "It plays films and music it has stored.", icon: "play.rectangle", does: "plays films it has stored")
        case 554, 8554: Word(name: "Camera picture", says: "It sends live video.", icon: "video", does: "sends live video")
        case 37777: Word(name: "Camera recorder", says: "It keeps the video of cameras.", icon: "video", does: "keeps the video of cameras")
        case 1883, 8883: Word(name: "Smart home messages", says: "Lamps, plugs and sensors talk to it.", icon: "lightbulb", does: "talks to lamps and sensors")
        case 6668: Word(name: "Smart home door", says: "Things that work with the Tuya or Smart Life app use it.", icon: "lightbulb", does: "works with the Tuya or Smart Life app")
        case 6053: Word(name: "Built by hand", says: "It runs ESPHome, which people use to build their own gadgets.", icon: "wrench.and.screwdriver", does: "runs ESPHome, which people use to build their own gadgets")
        case 8123: Word(name: "Home Assistant", says: "It runs a smart home.", icon: "house", does: "runs a smart home")
        case 1880: Word(name: "Smart home rules", says: "It decides what lamps and sensors do.", icon: "house", does: "runs rules for a smart home")
        case 3306, 5432, 6379, 27017, 9200: Word(name: "A database", says: "Programs keep their data in it.", icon: "cylinder.split.1x2", does: "keeps a database")
        case 25, 143, 587: Word(name: "Mail", says: "It passes on mail.", icon: "envelope", does: "passes on mail")
        case 389: Word(name: "Company directory", says: "A list of people and computers. Offices use it.", icon: "person.text.rectangle", does: "keeps a list of people")
        case 1900, 5357, 49152: Word(name: "Finding each other", says: "Devices use it to find each other.", icon: "dot.radiowaves.left.and.right", does: "looks for other devices")
        case 5060: Word(name: "Internet phone", says: "It takes phone calls over the internet.", icon: "phone", does: "takes phone calls")
        case 5222, 5223: Word(name: "Messages", says: "It passes on messages.", icon: "message", does: "passes on messages")
        case 51413: Word(name: "BitTorrent", says: "It shares downloads with others.", icon: "arrow.up.arrow.down", does: "shares downloads")
        case 5000: Word(name: "A web page or AirPlay", says: "Many devices use it for settings, or to play sound.", icon: "globe", does: "has a page with settings")
        case 80, 443, 8443, 8080, 3000, 7001, 8000, 8081, 8086, 8181, 8200, 8888, 9000, 9090, 9443, 10000: page
        default: Word(name: "Something else", says: "Pulse does not know what it is for.", icon: "questionmark.circle")
        }
    }

    /// The line under a door's name. Doors that do the same share one.
    static func text(_ all: [AroundMemory.Scan.Door]) -> String {
        guard let d = all.first else { return "" }
        let w = word(d.port), title = all.compactMap(\.title).first.map { $0.components(separatedBy: " \u{00b7} ").last ?? $0 }?.nonEmpty
        return "\(all.count == 1 ? "Port" : "Ports") \(AroundText.list(all.map { String($0.port) })). " + (title.flatMap { t in w.icon == "globe" ? "It calls itself \u{201C}\(t.count > 34 ? t.prefix(32) + "\u{2026}" : t)\u{201D}." : nil } ?? w.says)
    }

    /// Whether this door is out of place on such a device. On one that somebody vouched
    /// for only a door without any protection is.
    static func isUnusual(_ port: Int, on k: DeviceKind, settled: Bool) -> Bool {
        let computer = [.mac, .nas, .router].contains(k)
        switch port {
        case 23, 5555: return true
        case _ where settled: return false
        case 1080: return true
        case 22, 5900, 3389, 3306, 5432, 6379, 27017, 9200: return !computer
        case 139, 445, 548, 2049, 111, 21: return [.phone, .tablet, .watch, .tv, .speaker, .camera, .console, .buds].contains(k)
        default: return false
        }
    }
    static func unusual(_ s: AroundMemory.Scan, on k: DeviceKind, settled: Bool) -> [Int] { s.open.map(\.port).filter { isUnusual($0, on: k, settled: settled) } }

    /// What a device must be, going by its open doors.
    static func kind(_ open: [Int]) -> DeviceKind? {
        let p = Set(open)
        return p.contains(62078) ? .phone : !p.isDisjoint(with: [631, 9100, 515]) ? .printer : !p.isDisjoint(with: [554, 8554, 37777]) ? .camera : !p.isDisjoint(with: [8008, 8009, 6466, 6467]) ? .tv : p.contains(6668) ? .plug : p.contains(6053) ? .gadget : nil
    }

    /// "It prints, and it has a page with settings."
    static func sentence(_ open: [Int]) -> String {
        var all: [String] = []; for p in open { let d = word(p).does; if !d.isEmpty, !all.contains(d) { all.append(d) } }
        // What makes it special comes first, a page with settings has everybody.
        all = all.filter { $0 != page.does } + all.filter { $0 == page.does }
        switch all.count { case 0: return ""; case 1: return "It \(all[0])."; case 2: return "It \(all[0]), and it \(all[1])."; default: return "It \(all[0]), it \(all[1]), and it \(all[2])." }
    }

    /// Where a door has its mark on the circle. The order of the scan.
    static func place(_ port: Int, of n: Int) -> Int? { (n > ActiveProber.standardPorts.count ? ActiveProber.deepPorts : ActiveProber.standardPorts).firstIndex(of: UInt16(port)) }
}
