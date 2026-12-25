import AppKit
import SwiftUI

/// The tile in front of an update. Ice is for something under way.
struct UpdateTile: View {
    let icon: String, look: UpdateCardText.Look, size: CGFloat
    init(_ icon: String, _ look: UpdateCardText.Look, size: CGFloat) { self.icon = icon; self.look = look; self.size = size }
    var body: some View {
        switch look {
        case .tone(let t): PKTile(icon, t, size: size)
        case .ice:
            RoundedRectangle(cornerRadius: size * 0.27, style: .continuous).fill(ShareTile.back).frame(width: size, height: size)
                .overlay(PKIcon(icon, size: size * 0.48).foregroundStyle(Halo.Hue.ice.color)).accessibilityHidden(true)
        }
    }
}

/// How far along it is, or that it is still going when nobody can say.
struct UpdateBar: View {
    let bar: UpdateCardText.Bar
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        GeometryReader { g in
            Capsule(style: .circular).fill(PK.track)
            switch bar {
            case .part(let p): light.frame(width: max(6, g.size.width * p))
            case .moving:
                if still || PageDrawing.on { light.frame(width: g.size.width * 0.32) } else {
                    TimelineView(.animation) { t in
                        let part = t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
                        light.frame(width: g.size.width * 0.32).offset(x: g.size.width * (part * 1.32 - 0.32))
                    }
                }
            }
        }
        .frame(height: 6).clipShape(Capsule(style: .circular))
        .accessibilityElement().accessibilityLabel("Progress").accessibilityValue(value)
    }
    private var light: some View { Capsule(style: .circular).fill(LinearGradient(colors: [Halo.Hue.aqua.color, Halo.Hue.ice.color], startPoint: .leading, endPoint: .trailing)) }
    private var value: String { if case .part(let p) = bar { "\(Int(p * 100)) percent" } else { "Under way" } }
}

/// One state of an update, in the menu and on the Alerts page.
struct UpdateBox: View {
    let text: UpdateCardText
    /// Opens the rest of the story. nil where it is already open.
    var open: (() -> Void)?
    let act: (UpdateAct) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let open { Button(action: open) { head(text.hasMore) }.buttonStyle(PKRowButtonStyle()) } else { head(false) }
            if let bar = text.bar { UpdateBar(bar: bar).padding(EdgeInsets(top: 2, leading: 51, bottom: text.buttons.isEmpty ? 13 : 10, trailing: 12)) }
            if !text.buttons.isEmpty {
                AlertFlow(spacing: 8) {
                    ForEach(text.buttons, id: \.label) { b in Button(b.label) { act(b.act) }.buttonStyle(PKButtonStyle(kind: b.main ? .main : .plain)).accessibilityLabel("\(b.label), \(text.title)") }
                }
                .padding(EdgeInsets(top: 0, leading: 51, bottom: 11, trailing: 12))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private func head(_ opens: Bool) -> some View {
        HStack(spacing: 11) {
            UpdateTile(text.icon, text.look, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(text.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(PK.ink)
                Text(text.text).font(.system(size: 12)).foregroundStyle(PK.ink2).monospacedDigit()
            }
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            if opens { HomeChevron(size: 9.5) }
        }
        .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, text.buttons.isEmpty && text.bar == nil ? 10 : 8)
    }
}

/// The update on the Alerts page: what it is, what is new, and the switch.
struct UpdateDetail: View {
    @ObservedObject var updater: Updater
    let card: UpdateCard
    @EnvironmentObject var router: PulseRouter

    private var done: UpdateDone? { if case .done(let d) = card { d } else { nil } }
    private var version: PulseVersion? { done?.now ?? updater.log.found }

    var body: some View {
        let t = UpdateCardText.make(card, found: updater.log.found, have: Updater.version)
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                if let done { AlertHead("checkmark", .ok, t.title, UpdateWords.done(done)) } else {
                    AlertHead("pulse", .ok, version.map { "Mojo Pulse \($0.short)" + (card == .ready ? " is ready" : "") } ?? "Mojo Pulse", version.map { "Found \(AlertWords.midSentence(AlertWords.moment($0.found)))" } ?? "")
                }
                if card == .ready {
                    AlertFirst(tone: .ok, title: "Install it when it suits you", text: "Pulse closes and opens again by itself. It takes a few seconds, and your Mac does not restart.", hasButtons: true, says: "When you have time") {
                        Button("Update now") { run(.install) }.buttonStyle(.pkMain)
                    }
                } else if done == nil { PKCard { UpdateBox(text: t, act: run) } }
                if let news = version?.news, !news.isEmpty { whatIsNew(news) }
                itself
                about
                if done == nil {
                    block("Is it really from us?", "Pulse installs only what Native Mojo has signed. If someone changed the file on the way, Pulse deletes it and you keep the version you have.")
                    if !updater.phase.isBusy { block("If you leave it", UpdateWords.leaving(updater.log, updatesItself: updater.updatesItself)) }
                }
                foot
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(EdgeInsets(top: 10, leading: 24, bottom: 26, trailing: 24))
        }
        .onAppear { updater.refresh() }
    }

    private func whatIsNew(_ news: [String]) -> some View {
        PKCard {
            VStack(alignment: .leading, spacing: 7) {
                Text("What is new in \(version?.short ?? "")").font(.system(size: 13, weight: .semibold)).foregroundStyle(PK.ink).padding(.bottom, 1).accessibilityAddTraits(.isHeader)
                ForEach(news, id: \.self) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        PKIcon("checkmark", size: 11).foregroundStyle(PK.teal)
                        Text(line).font(.system(size: 13)).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                }
            }
            .padding(EdgeInsets(top: 12, leading: 16, bottom: 13, trailing: 16))
        }
    }

    private var itself: some View {
        PKCard {
            HStack(spacing: 11) {
                UpdateTile("arrow.triangle.2.circlepath", .ice, size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Let Pulse update itself").font(.system(size: 13, weight: .semibold)).foregroundStyle(PK.ink)
                    Text("While you are away. It then tells you what changed.").font(.system(size: 12)).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                PKSwitch(label: "Let Pulse update itself", isOn: Binding(get: { updater.updatesItself }, set: { updater.updatesItself = $0 }))
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
        }
    }

    private var about: some View {
        PKCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    PKIcon("clock", size: 13).foregroundStyle(PK.down)
                    Text("About this update").font(.system(size: 13, weight: .semibold)).foregroundStyle(PK.ink).accessibilityAddTraits(.isHeader)
                }
                AlertColumns {
                    ForEach(UpdateWords.facts(done: done, found: version, have: Updater.version), id: \.0) { name, value in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(name).font(.system(size: 12)).foregroundStyle(PK.ink2)
                            Text(value).font(.system(size: 13, weight: .semibold)).foregroundStyle(PK.ink)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
                    }
                }
            }
            .padding(EdgeInsets(top: 12, leading: 16, bottom: 13, trailing: 16))
        }
    }

    private func block(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(PK.ink).accessibilityAddTraits(.isHeader)
            Text(text).font(.system(size: 13)).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 600, alignment: .leading)
        }
    }

    @ViewBuilder private var foot: some View {
        AlertFlow(spacing: 8) {
            switch card {
            case .done:
                Button("OK") { run(.seen) }.buttonStyle(.pkMain)
                Button("Something is wrong") { run(.wrong) }.buttonStyle(.pk)
            case .ready, .failed:
                Button("Not now") { run(.notNow) }.buttonStyle(.pk)
                if updater.log.found != nil { Button("Skip this version") { run(.skip) }.buttonStyle(.pk) }
            default: EmptyView()
            }
        }
    }

    private func run(_ act: UpdateAct) { if act == .disk { router.open(.disk) } else { UpdateDo.run(act, updater) } }
}

/// What a button does when it needs nothing but the update.
@MainActor enum UpdateDo {
    static func run(_ act: UpdateAct, _ u: Updater) {
        switch act {
        case .install: u.install()
        case .anyway: u.installAnyway()
        case .stop: u.stop()
        case .notNow: u.notNow()
        case .skip: u.skip()
        case .seen: u.seen()
        case .website: NSWorkspace.shared.open(URL(string: "https://mojopulse.io")!); u.notNow()
        case .wrong: NSWorkspace.shared.open(URL(string: "https://github.com/NativeMojo/mojo-pulse/issues")!)
        case .see, .disk: break
        }
    }
}

/// The longer texts on the update's page.
enum UpdateWords {
    static func done(_ d: UpdateDone, now: Date = Date(), calendar: Calendar = .current) -> String {
        UpdateCardText.when(d.at, now: now, calendar: calendar) + (d.byItself && d.seconds != nil ? ", while this Mac was not in use" : "")
    }

    static func leaving(_ log: UpdateLog, updatesItself: Bool) -> String {
        if updatesItself, let v = log.found, log.mayInstallAlone(v.build) { return "Pulse installs it by itself while you are away. Skip this version, and nothing happens until the next one." }
        return (log.timesLater == 0 ? "Pulse asks once more in a week." : "Pulse does not ask again.") + " Skip this version, and you hear nothing until the next one."
    }

    static func facts(done: UpdateDone?, found: PulseVersion?, have: String) -> [(String, String)] {
        if let done {
            return [("Before", done.before), ("Now", done.now.name)] + (done.seconds.map { [("Pulse was closed for", $0 == 1 ? "1 second" : "\($0) seconds")] } ?? [])
        }
        guard let found else { return [("You have", have)] }
        return [("You have", have), ("New", found.name)] + (found.bytes > 0 ? [("Download", "\(max(1, Int((Double(found.bytes) / 1_000_000).rounded()))) MB")] : [])
    }
}
