#if DEBUG
import AppKit

/// A copy of Pulse that does nothing but update itself, to try a real update
/// from start to finish. It runs only from a bundle made by
/// `scripts/try-update.sh`: another name, a local feed and a key of its own,
/// so it never touches the real Pulse. It has no icon and no windows; it reads
/// what to do from a file and writes down everything that happens.
@MainActor enum UpdateTrial {
    static let folder = Bundle.main.object(forInfoDictionaryKey: "PulseUpdateTrial") as? String

    static func run(in folder: String) -> Never {
        let app = NSApplication.shared, d = Trial(folder)
        app.delegate = d; app.setActivationPolicy(.prohibited); app.run()
        exit(0)
    }

    @MainActor private final class Trial: NSObject, NSApplicationDelegate {
        let file: URL, orders: URL, updater = Updater()
        var testing = false, away = false, front = false, last = ""
        init(_ folder: String) { let f = URL(fileURLWithPath: folder); file = f.appendingPathComponent("log.txt"); orders = f.appendingPathComponent("do.txt"); super.init() }

        func applicationDidFinishLaunching(_ n: Notification) {
            Updater.quietEvery = 1
            updater.isTesting = { [weak self] in self?.testing ?? false }
            updater.isAway = { [weak self] in self?.away ?? false }
            updater.isInFront = { [weak self] in self?.front ?? false }
            updater.tell = { [weak self] in self?.write("told \($0.short)") }
            updater.heard = { [weak self] in
                var e: NSError? = $0 as NSError, all: [String] = []
                while let x = e, all.count < 8 { all.append("\(x.domain) \(x.code) \(x.localizedDescription)"); e = x.userInfo[NSUnderlyingErrorKey] as? NSError }
                self?.write("heard " + all.joined(separator: " <- "))
            }
            updater.showFailure = { [weak self] in self?.write("showed the failure") }
            write("open \(Updater.version) build \(Updater.build)")
            updater.start()
            Task {
                while true {
                    look()
                    if let text = try? String(contentsOf: orders, encoding: .utf8), !text.isEmpty {
                        try? FileManager.default.removeItem(at: orders)
                        for line in text.split(whereSeparator: \.isNewline) { obey(String(line)) }
                    }
                    try? await Task.sleep(for: .milliseconds(40))
                }
            }
        }
        func applicationWillTerminate(_ n: Notification) { updater.closing(); look(); write("closed") }

        private func obey(_ order: String) {
            write("> " + order)
            switch order {
            case "check": updater.checkNow()
            case "daily": updater.checkAsDaily()
            case "install": updater.install()
            case "banner": updater.install(fromBanner: true)
            case "anyway": updater.installAnyway()
            case "stop": updater.stop()
            case "later": updater.notNow()
            case "skip": updater.skip()
            case "seen": updater.seen()
            case "back": updater.backOnline()
            case "itself on": updater.updatesItself = true
            case "itself off": updater.updatesItself = false
            case "test on": testing = true
            case "test off": testing = false
            case "away on": away = true
            case "away off": away = false
            case "quit": NSApp.terminate(nil)
            default: write("unknown order")
            }
        }

        private func look() {
            let card = updater.card.map { UpdateCardText.make($0, found: updater.log.found, have: Updater.version) }
            var phase = "\(updater.phase)"
            if case .getting = updater.phase { phase = "getting" }
            let now = "phase \(phase) | check \(updater.check) | card \(card?.title ?? "none") | settings \(UpdateHeader.make(version: Updater.version, found: updater.log.found, phase: updater.phase, check: updater.check).text)" + (updater.log.done.map { " | closed for \($0.seconds.map(String.init) ?? "?") s, new: \($0.now.news.joined(separator: " / "))" } ?? "")
            if now != last { last = now; write(now) }
        }

        private func write(_ s: String) {
            let line = Data("\(Date().formatted(.dateTime.hour().minute().second(.twoDigits).secondFraction(.fractional(2)))) \(s)\n".utf8)
            if let h = try? FileHandle(forWritingTo: file) { h.seekToEndOfFile(); h.write(line); try? h.close() } else { try? line.write(to: file) }
        }
    }
}
#endif
