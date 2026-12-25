import AppKit
import SwiftUI

/// "What this Mac shares": every line a report holds, exactly as it is sent, and
/// how much stays here. The same page before and after turning it on.
struct SharePage: View {
    let s: PulseServices
    @EnvironmentObject private var router: PulseRouter
    @ObservedObject private var sharing: OtherMacs
    @ObservedObject private var memory: AlertMemory
    @State private var list: ShareList?
    @State private var failed = false

    init(s: PulseServices) { self.s = s; sharing = s.sharing; memory = s.engine.memory }

    private var sent: OtherMacs.Sent? { sharing.isOn ? sharing.saved.sent : nil }

    var body: some View {
        let facts = sent?.facts ?? list?.facts ?? [], empty = list != nil && facts.isEmpty
        let sub = failed ? "The list could not be made" : list == nil ? "Putting the list together" : empty ? "Nothing to send this week" : ShareText.subtitle(sharing.saved)
        Group {
            if failed || list == nil || empty {
                PKPage("What this Mac shares", sub, flush: true, tools: { if list != nil || failed { control } }) {
                    if failed {
                        AlertCenter("questionmark.circle", .watch, "Pulse could not read this Mac\u{2019}s history", "So it cannot show what it would send. Nothing is sent until it can.") {
                            Button("Try again") { if memory.failed { memory.reload() }; Task { await load() } }.buttonStyle(.pkMain)
                        }
                    } else if empty {
                        AlertCenter("checkmark", .ok, "Nothing to share this week", "No known app caused an alert, so there is nothing to count. Pulse sends no report.") {}
                    } else {
                        AlertCenter("clock", .neutral, "Putting the list together", "Pulse is counting this week\u{2019}s alerts on this Mac. This takes a few seconds.") {}
                    }
                }
            } else if let list {
                PKPage("What this Mac shares", sub, tools: { control }) { content(facts, list) }
            }
        }
        .task(id: sharing.saved.sent) { await load() }
    }

    @ViewBuilder private var control: some View {
        if sharing.isOn { Button("Stop sharing") { router.stopSharing(sharing) }.buttonStyle(.pk) } else { Button("Turn on") { sharing.turnOn() }.buttonStyle(.pkMain) }
    }

    private func load() async {
        #if DEBUG
        if let fake = Self.preview { list = fake.list; failed = fake.failed; return }
        #endif
        let made = await sharing.list()
        guard !Task.isCancelled else { return }
        list = made; failed = made == nil
    }

    #if DEBUG
    static var preview: (list: ShareList?, failed: Bool)?
    #endif

    @ViewBuilder private func content(_ facts: [ShareFact], _ list: ShareList) -> some View {
        ShareEdge()
        PKSection(sent == nil ? (sharing.isOn ? "Will be sent" : "Would be sent") : "Sent this week") {
            ShareTable(lines: facts.map { ShareText.line($0, sharing.apps) })
            Text("Only parts of macOS and apps on MojoVerify\u{2019}s public list are counted. Your company\u{2019}s own apps are not on it.")
                .font(.system(size: 12)).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 2).padding(.top, 1)
        }
        if sharing.isOn { PKSection("What came back") { back } }
        HStack(alignment: .top, spacing: 18) {
            VStack(alignment: .leading, spacing: 7) {
                // The note goes under the title when both do not fit on one line.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) { keptTitle; Spacer(minLength: 0); keptNote }
                    VStack(alignment: .leading, spacing: 1) { keptTitle; keptNote }
                }
                .padding(.horizontal, 2)
                PKCard {
                    PKRow("Alerts about apps not on the public list", "\(list.kept.apps)")
                    PKRow("File, project and script names", "\(list.kept.files)")
                    PKRow("Wi-Fi, network and device names", "\(list.kept.names)")
                    PKRow("Addresses", "\(list.kept.addresses)", last: true)
                }
            }
            PKSection("Sent with it") {
                PKCard {
                    PKRow("macOS version, checked but not stored", "\(sharing.os)")
                    PKRow("Week", sent?.week ?? list.week, last: number == nil)
                    if let number { PKRow("This Mac\u{2019}s number, for support", last: true) { ShareNumber(id: number) } }
                }
            }
        }
    }

    private var keptTitle: some View { Text("Kept on this Mac").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(PK.ink).fixedSize().accessibilityAddTraits(.isHeader) }
    private var keptNote: some View { Text("Not even these counts are sent").font(.system(size: 12)).foregroundStyle(PK.ink2).fixedSize() }

    private var number: String? { sharing.isOn ? sharing.saved.id : nil }

    private var back: some View {
        let rows = ShareText.back(sharing.saved.news, sharing.apps, memory) { sharing.software($0.path ?? OtherMacs.guess($0.name)) }
        return PKCard {
            if rows.isEmpty {
                PKRow("Not enough Macs share yet", sub: "Pulse uses a fact only when at least 20 Macs report the same. Until then it learns from this Mac alone, as before.", last: true, lead: { ShareTile() }, trail: {})
            } else {
                ForEach(rows) { r in PKRow(r.title, sub: r.text, last: r.id == rows.last?.id, lead: { PKTile("checkmark", .ok) }, trail: { Text("\(r.macs) or more Macs") }) }
            }
        }
    }
}

/// Every line of a report: in words, and exactly as it is sent.
private struct ShareTable: View {
    let lines: [ShareText.Line]
    @State private var width: CGFloat = 858
    var body: some View {
        let shares: [CGFloat] = width < 700 ? [30, 23, 15, 32] : [27, 21, 14, 38], columns = zip(["What", "What happened", "How often", "Sent exactly as"], shares).map { PKColumn($0, $1) }
        PKTable(columns) {
            ForEach(lines) { l in
                PKCells(columns, last: l.id == lines.last?.id) {
                    HStack(spacing: 10) { PKTile(l.icon, size: 26); Text(l.what).font(.system(size: 13, weight: .semibold)).foregroundStyle(PK.ink) }
                    Text(l.happened).foregroundStyle(PK.ink2)
                    Text(l.often).foregroundStyle(PK.ink2)
                    Text(l.exact).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(PK.ink2).textSelection(.enabled)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

/// This Mac's number at MojoVerify, short, with a way to copy all of it.
struct ShareNumber: View {
    let id: String
    @State private var copied = false
    var body: some View {
        Text(id.count > 14 ? id.prefix(13) + "\u{2026}" : id).font(.system(size: 11.5, design: .monospaced)).lineLimit(1).fixedSize().help(id)
        Button(copied ? "Copied" : "Copy") {
            AlertMenu.copy(id); copied = true
            Task { try? await Task.sleep(for: .seconds(2)); copied = false }
        }
        .buttonStyle(.pk).accessibilityLabel("Copy this Mac\u{2019}s number")
    }
}

/// Two Macs on blue: the mark of everything other Macs have a part in.
struct ShareTile: View {
    var size: CGFloat = 30
    static let back = PK.pair(0xe0ecf9, 0x182b44)
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous).fill(Self.back).frame(width: size, height: size)
            .overlay(PKIcon("macs", size: size * 0.46).foregroundStyle(Halo.Hue.ice.color)).accessibilityHidden(true)
    }
}
/// Beside something kept quiet because other Macs know it.
struct ShareTag: View {
    var body: some View {
        HStack(spacing: 5) { PKIcon("macs", size: 10.5).accessibilityHidden(true); Text("Other Macs").font(.system(size: 12, weight: .semibold)) }
            .lineLimit(1).fixedSize().foregroundStyle(Halo.Hue.ice.color).padding(.horizontal, 9).padding(.vertical, 2).background(ShareTile.back, in: Capsule(style: .circular))
    }
}

/// In an alert that many other Macs have too.
struct ShareCard: View {
    let kind: ShareFact.Kind, app: String, isPart: Bool, seen: Int, macs: Int?
    var body: some View {
        let text = ShareText.others(kind, app: app, isPart: isPart, seen: seen, macs: macs)
        PKCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 7) {
                    PKIcon("macs", size: 13).foregroundStyle(Halo.Hue.ice.color)
                    Text("Other Macs see this too").font(.system(size: 13, weight: .semibold)).foregroundStyle(PK.ink).accessibilityAddTraits(.isHeader)
                }
                .padding(.bottom, 9)
                ShareDots(macs: macs ?? seen, seen: seen)
                (Text(text.who).fontWeight(.semibold).foregroundStyle(PK.ink) + Text(" " + text.rest)).font(.system(size: 13)).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true).padding(.top, 7)
            }
            .padding(EdgeInsets(top: 12, leading: 16, bottom: 13, trailing: 16))
        }
    }
}

// MARK: - The two questions

enum ShareQuestion { case start, stop }

extension PulseRouter {
    /// Asks first, when there is something to delete.
    func stopSharing(_ sharing: OtherMacs) {
        if sharing.saved.sent != nil || sharing.saved.attempt != nil { question = .stop } else { sharing.turnOff() }
    }
}

/// Asked over the whole window. Escape is always the answer that shares nothing new
/// and deletes nothing.
struct ShareAsk: View {
    let question: ShareQuestion
    let sharing: OtherMacs
    @EnvironmentObject private var router: PulseRouter
    @Environment(\.colorScheme) private var look
    @AccessibilityFocusState private var here: Bool

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .top) {
                (look == .dark ? PK.hex(0x03080e).opacity(0.62) : PK.hex(0x101e31).opacity(0.34)).contentShape(Rectangle()).onTapGesture {}
                ScrollView {
                    card.frame(maxWidth: question == .start ? 640 : 460).padding(.horizontal, 24)
                        .padding(.top, question == .start ? min(64, max(24, (g.size.height - 640) / 2)) : 180).padding(.bottom, 24).frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal).onAppear { here = true }
    }

    private func close() { if question == .start { sharing.declined() }; router.question = nil }

    private var card: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return VStack(alignment: .leading, spacing: 14) { if question == .start { start } else { stop } }
            .font(.system(size: 13)).foregroundStyle(PK.ink).padding(EdgeInsets(top: 22, leading: 24, bottom: 20, trailing: 24)).frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(PK.bg).shadow(color: .black.opacity(look == .dark ? 0.55 : 0.3), radius: 40, y: 30)).overlay(shape.strokeBorder(Halo.Hue.aqua.color.opacity(0.27)))
    }

    private func title(_ t: String) -> some View { Text(t).font(.system(size: 19, weight: .semibold)).kerning(-0.3).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader).accessibilityFocused($here) }
    private func words(_ t: String) -> some View { Text(t).foregroundStyle(PK.ink2).lineSpacing(2).fixedSize(horizontal: false, vertical: true) }

    @ViewBuilder private var start: some View {
        HStack(spacing: 12) { ShareTile(size: 34); title("Let Pulse learn from other Macs?") }
        words("Pulse already learns what is normal on this Mac. It can also learn from others that take part, so a new app causes fewer false alarms. In return, this Mac shares a few counts. There is no account.")
        ShareEdge()
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            PKIcon("shield", size: 14).foregroundStyle(PK.blue)
            (Text("Security alerts never use it.").fontWeight(.semibold) + Text(" Pulse decides about malware and fake apps on its own.").foregroundStyle(PK.ink2)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 13).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading).background(PK.greenBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        VStack(alignment: .leading, spacing: 3) {
            Text("Good to know").font(.system(size: 13, weight: .semibold)).padding(.bottom, 1).accessibilityAddTraits(.isHeader)
            ForEach(Self.know, id: \.self) { k in
                HStack(alignment: .firstTextBaseline, spacing: 8) { Circle().fill(PK.ink2).frame(width: 4, height: 4).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 2.5 }.accessibilityHidden(true); Text(k).font(.system(size: 12)).foregroundStyle(PK.ink2).fixedSize(horizontal: false, vertical: true) }.padding(.leading, 4)
            }
        }
        words("You can stop at any time, which deletes what this Mac sent.")
        HStack(spacing: 8) {
            Button("See the exact list") { router.question = nil; router.open(.settings) { $0.sharing = true } }.buttonStyle(.pk)
            Spacer(minLength: 0)
            Button("Not now") { close() }.buttonStyle(.pk).keyboardShortcut(.cancelAction)
            Button("Turn on") { router.question = nil; sharing.turnOn() }.buttonStyle(.pkMain)
        }
    }
    static let know = ["MojoVerify\u{2019}s servers log your internet address and the time, like any website. They do not log what was sent.",
                       "For up to a day, staff who run the database could see which counts came from the same Mac. Backups can keep that longer.",
                       "While few Macs take part, someone with that access might also guess which counts belong together."]

    @ViewBuilder private var stop: some View {
        title("Stop sharing and delete what this Mac sent?")
        words("MojoVerify deletes this Mac\u{2019}s key and every count it sent. Backups may keep a copy for longer.")
        words("Pulse goes on learning from this Mac alone. Alerts keep working, and you may see a few more than before.")
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            Button("Keep sharing") { close() }.buttonStyle(.pk).keyboardShortcut(.cancelAction)
            Button("Stop and delete") { router.question = nil; sharing.turnOff() }.buttonStyle(AlertButtonStyle(look: .danger))
        }
    }
}
