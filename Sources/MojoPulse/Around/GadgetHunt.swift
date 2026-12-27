import AIModel
import Foundation

/// "What is it?": the user unplugs things one by one, and Pulse keeps asking one
/// gadget whether it is still there. From the design signed off on 2026-12-27.
struct Hunt: Equatable {
    /// `asks` is before the first time, `slow` when it never answers, `brief` after a
    /// short silence, `waits` until it is there again.
    enum Step: Equatable { case asks, refused, here, slow, gone, brief(Int), waits, mystery, sure }
    struct Beat: Equatable { var at: Date, ok: Bool }
    static let every: TimeInterval = 2, misses = 5, kept = 30
    /// A silence this short is a gadget that sleeps, not a plug that was pulled.
    static let nap: TimeInterval = 25, most: TimeInterval = 45 * 60
    /// Nobody unplugs things for this long. The page was left open.
    static let end: TimeInterval = 3 * 3600

    var step = Step.here, beats: [Beat] = [], listens = false
    /// When it last answered, and since when it is gone.
    var seen: Date?, goneAt: Date?
    var isBack = false, saved = false
    private var answered = 0

    init(_ step: Step = .here) { self.step = step }

    private var silent: Int { beats.reversed().prefix { !$0.ok }.count }

    mutating func beat(_ ok: Bool, now: Date) {
        beats.append(.init(at: now, ok: ok)); if beats.count > Self.kept { beats.removeFirst(beats.count - Self.kept) }
        if ok { seen = now; answered += 1 }
        switch step {
        case .here:
            guard silent >= Self.misses else { return }
            // Gone is only who was here.
            if answered >= 3, let seen { step = .gone; goneAt = seen; isBack = false; saved = false } else { step = .waits }
        case .gone:
            if ok {
                if saved { step = .sure } else if !isBack, let t = goneAt, now.timeIntervalSince(t) < Self.nap { step = .brief(max(1, Int(now.timeIntervalSince(t)))) } else { isBack = true }
            } else if isBack, silent >= Self.misses { isBack = false; goneAt = seen }
        case .waits: if ok { step = .here }
        default: break
        }
    }

    mutating func goOn() { step = step == .gone && !isBack ? .waits : .here; saved = false; isBack = false; if step == .here, let l = beats.last, !l.ok { beats = [] } }
    /// The user said what it is. If it is back already, that settles it.
    mutating func save() { saved = true; if isBack { step = .sure } }
}

/// Asks the gadget, every two seconds, while the page is open.
@MainActor final class GadgetHunt: ObservableObject {
    @Published var hunt = Hunt(.asks)
    private var task: Task<Void, Never>?
    var isRunning: Bool { task != nil }

    /// `ip` is where it is now, `look` reads the list of neighbors again.
    func start(ip: @escaping () -> String?, look: @escaping () -> Void) {
        stop(); hunt = Hunt()
        task = Task { [weak self] in
            let began = Date(); var way: Way?, n = 0, at: String?
            while !Task.isCancelled {
                let t = Date(); n += 1
                if t.timeIntervalSince(began) > Hunt.end { self?.hunt.step = .mystery; self?.task = nil; return }
                // Once it is gone, its last address is where it will be back.
                at = ip() ?? at; guard let here = at else { self?.hunt.step = .waits; try? await Task.sleep(for: .seconds(2)); continue }
                if way == nil {
                    let w = await Self.way(here); if Task.isCancelled { return }
                    way = w; if w == .listen { self?.hunt.listens = true; self?.hunt.step = .slow }
                    if w == .refused { self?.hunt.step = .refused; return }
                }
                let ok = await Self.ask(here, way!)
                guard let self, !Task.isCancelled else { return }
                self.hunt.beat(ok, now: Date())
                if self.hunt.step == .here, Date().timeIntervalSince(began) > Hunt.most { self.hunt.step = .mystery }
                if [.sure, .mystery].contains(self.hunt.step) { self.task = nil; return }
                // It can come back with another address.
                if [.gone, .waits].contains(self.hunt.step), n % 5 == 0 { look() }
                try? await Task.sleep(for: .seconds(max(0.2, Hunt.every - Date().timeIntervalSince(t))))
            }
        }
    }
    func stop() { task?.cancel(); task = nil }

    // MARK: How to ask

    enum Way: Equatable { case door(UInt16), ping, listen, refused }

    /// A door that says "no" is the best one: it is an answer, and it costs the gadget nothing.
    nonisolated static func way(_ ip: String) async -> Way {
        let all = await withTaskGroup(of: (UInt16, ActiveProber.Reply).self) { g in
            for p in [9, 80, 443, 6668, 22] as [UInt16] { g.addTask { (p, await ActiveProber.checkPort(ip: ip, port: p, timeout: 1.6)) } }
            var out: [UInt16: ActiveProber.Reply] = [:]; for await (p, r) in g { out[p] = r }; return out
        }
        if let p = all.filter({ $0.value == .closed }).keys.min() ?? all.filter({ $0.value == .open }).keys.min() { return .door(p) }
        if await ActiveProber.pingTTL(ip) != nil { return .ping }
        return await ActiveProber.isLocalNetworkDenied() ? .refused : .listen
    }
    nonisolated static func ask(_ ip: String, _ way: Way) async -> Bool {
        switch way {
        case .door(let p): return await ActiveProber.checkPort(ip: ip, port: p, timeout: 1.6) != .silent
        case .ping: return await ActiveProber.pingTTL(ip) != nil
        case .listen, .refused:
            // The knock makes macOS look for it. Whether it is there says macOS's own table.
            _ = await ActiveProber.checkPort(ip: ip, port: 9, timeout: 1)
            return await Task.detached(priority: .utility) { Shell.run("/usr/sbin/arp", ["-anl"], timeout: 3).map { isHeard(ip, in: $0) } ?? false }.value
        }
    }
    /// The fourth column says for how long its last sign of life still counts.
    nonisolated static func isHeard(_ ip: String, in table: String) -> Bool {
        table.split(separator: "\n").contains { l in
            let c = l.split(whereSeparator: \.isWhitespace); return c.count > 4 && c[0] == ip && c[1] != "(incomplete)" && c[3] != "expired" && c[3] != "(none)"
        }
    }
}

/// What the page "What is it?" says at each step.
struct HuntText: Equatable {
    enum Act: Equatable { case start, cancel, goOn, stop, nothing, away, flag, done, settings }
    struct Button: Equatable { var act: Act, label: String; var main = false }
    var title: String, text: String, pill: DeviceStory.Pill, buttons: [Button], trace = "", good = false
    /// Whether the gadget is not there, so its picture fades.
    var faded = false, asksWhat = false

    static func make(_ h: Hunt, name: String, noun: String = "gadget", flagged: Bool = false) -> HuntText {
        let stop = Button(act: .stop, label: "Stop"), on = Button(act: .goOn, label: "Keep going", main: true), gone = h.goneAt.map { NetText.clock($0) } ?? ""
        let here = h.listens ? "Pulse hears it" : h.beats.contains { !$0.ok } ? "It answers most knocks" : "It answers every knock"
        switch h.step {
        case .asks: return .init(title: "Pulse will knock on it", text: "To see when it goes away, Pulse asks it every 2 seconds if it is there. The gadget may notice.", pill: .init(icon: "eye", text: "Only listening"), buttons: [.init(act: .start, label: "Start", main: true), .init(act: .cancel, label: "Cancel")])
        case .refused: return .init(title: "macOS does not let Pulse ask it", text: "Allow Mojo Pulse in System Settings, under Privacy and Security, Local Network.", pill: .init(icon: "exclamationmark.triangle", text: "Not allowed"), buttons: [.init(act: .settings, label: "Open System Settings", main: true), stop])
        case .here: return .init(title: "Now unplug something", text: h.listens ? "Start with smart plugs, lamps and sensors. Leave each thing unplugged for 5 minutes. If the gadget is still here, plug it back in and try the next one." : "Start with smart plugs, lamps and sensors. Count to ten. If the gadget is still here, plug it back in and try the next one.",
                                       pill: .init(icon: "waveform.path.ecg", text: h.listens ? "Listening" : "It is here"), buttons: [.init(act: .nothing, label: "Nothing works"), stop], trace: here)
        case .slow: return .init(title: "This takes a little longer", text: "It never answers, so Pulse listens for it. Leave each thing unplugged for 5 minutes.", pill: .init(icon: "waveform.path.ecg", text: "Listening"), buttons: [on, stop], trace: "Pulse hears it")
        case .gone where h.saved: return .init(title: "Now plug it back in", text: "When it comes back, Pulse is sure.", pill: .init(icon: "checkmark", text: "Gone for \(long(h))"), buttons: [stop], trace: "It stopped answering at \(gone)", good: true, faded: true)
        case .gone: return .init(title: "It just went away", text: "So it was probably what you unplugged last. Say what it is, and plug it back in. When it comes back, Pulse is sure.", pill: h.isBack ? .init(icon: "arrow.triangle.2.circlepath", text: "It is back") : .init(icon: "checkmark", text: "Gone for \(long(h))"),
                                 buttons: [.init(act: .goOn, label: "It was something else"), stop], trace: h.isBack ? "It is back" : "It stopped answering at \(gone)", good: true, faded: !h.isBack, asksWhat: true)
        case .brief(let n): return .init(title: "That was not it", text: "It was silent for \(n) seconds, and came back by itself. Some gadgets sleep now and then.", pill: .init(icon: "arrow.triangle.2.circlepath", text: "It is back"), buttons: [on, stop], trace: here)
        case .waits: return .init(title: "Waiting for it", text: h.goneAt == nil ? "It does not answer right now. It may be asleep, or it just left." : "Plug everything back in. Once it is here again, go on with the next thing.", pill: .init(icon: "questionmark.circle", text: "Not here yet"), buttons: [stop], trace: "It does not answer", faded: true)
        case .mystery: return .init(title: "It is still a mystery", text: "It may have a battery, or sit in the attic or garage. Keep it away from your other devices.", pill: .init(icon: "questionmark.circle", text: "Still here"), buttons: [.init(act: .away, label: "Put it on its own", main: true)] + (flagged ? [] : [.init(act: .flag, label: "Flag it")]) + [stop], trace: here)
        case .sure: return .init(title: "This is your \(AlertWords.lowerFirst(name))", text: "It went away when you unplugged it, and came back with it.", pill: .init(icon: "checkmark", text: "Pulse is sure"), buttons: [.init(act: .done, label: "Done", main: true)], good: true)
        }
    }
    private static func long(_ h: Hunt) -> String {
        let t = Int((h.beats.last?.at ?? Date()).timeIntervalSince(h.goneAt ?? Date())); return t < 60 ? NetText.count(max(1, t), "second", "seconds") : NetText.count(t / 60, "minute", "minutes")
    }
}
