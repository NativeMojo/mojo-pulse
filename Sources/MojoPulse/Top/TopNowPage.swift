import SwiftUI

enum ProcessView: Hashable, Sendable { case top, all, earlier }

/// Where someone is in Processes.
struct TopWhere: Hashable, Sendable {
    var tab = ProcessView.top
    /// Top now: the app whose parts are open.
    var app: String?
    /// Earlier: the hour and what is shown.
    var hour: Date?
}

/// What uses the most right now, and the parts of one app.
struct TopNowPage: View {
    let s: PulseServices; @ObservedObject var top: TopModel; let tabs: PKBar<ProcessView>
    @EnvironmentObject private var router: PulseRouter
    @StateObject private var parts = TopPartsModel()
    @State private var quitting: ProcInfo?
    @State private var couldNot: String?

    var body: some View {
        let f = top.facts, app = router.top.app.flatMap(top.app)
        PKPage("Processes", TopWords.subtitle(f, failed: top.failed), flush: true, tabs: tabs) {
            PinButton(kind: .processes, pins: s.pins)
        } content: {
            GeometryReader { g in ScrollViewReader { reader in
                let width = g.size.width, space = g.size.height - TopFrame<EmptyView, EmptyView>.over - 46 - (f?.stuck == nil ? 0 : 37)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if let f { TopStage(facts: f, width: width, space: space, picked: $router.top.app) { quitting = stuck(f) } } else if top.failed { TopFailed(width: width, space: space) { top.again() } } else { TopWaiting(width: width, space: space) }
                        if let app {
                            TopPartsCard(app: app, color: color(app, f), model: parts, details: { router.open(.processes) { $0.inspect = app.asProcInfo } }, quit: TopQuit.can(app) ? { quitting = app.asProcInfo } : nil) { router.top.app = nil }
                                .padding(.horizontal, 22).padding(.top, 14).padding(.bottom, 20).id("parts")
                        } else if f != nil { Text(TopWords.foot).font(.system(size: 12)).foregroundStyle(PK.ink2).padding(.horizontal, 22).padding(.top, 11).padding(.bottom, 18) }
                    }
                }
                .keepsScroll()
                // In a low window the parts would open out of sight.
                .onChange(of: router.top.app) { _, a in if a != nil { Task { try? await Task.sleep(for: .milliseconds(60)); withAnimation(PageDrawing.on ? nil : .easeOut(duration: 0.25)) { reader.scrollTo("parts") } } } }
            } }
        }
        .task(id: router.top.app) { if let id = router.top.app, let a = top.app(id) { await parts.follow(a) { top.app(id) } } }
        // It quit while its parts were open.
        .onChange(of: f?.at) { if let id = router.top.app, f != nil, top.app(id) == nil { router.top.app = nil } }
        .confirmationDialog("Quit \(quitting?.name ?? "")?", isPresented: Binding { quitting != nil } set: { if !$0 { quitting = nil } }) {
            Button("Quit", role: .destructive) { if let p = quitting, !TopQuit.end(p) { couldNot = p.name }; quitting = nil }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Unsaved changes in it may be lost.") }
        .alert("Could not quit \(couldNot ?? "")", isPresented: Binding { couldNot != nil } set: { if !$0 { couldNot = nil } }) { Button("OK", role: .cancel) {} } message: { Text("It belongs to macOS or to another user, so Pulse is not allowed to quit it.") }
    }

    private func color(_ a: AppUse, _ f: TopFacts?) -> Color { let r = f?.rows.first { $0.id == a.id }; return TopPalette.color(r?.slot ?? top.colors(for: [a.id])[a.id], stuck: r?.stuck ?? false) }
    /// The one copy that is stuck, when an app has several.
    private func stuck(_ f: TopFacts) -> ProcInfo? {
        guard let id = f.stuck?.app, let a = top.app(id) else { return nil }
        return s.processes.current.hot.first { a.roots.contains($0.pid) } ?? a.asProcInfo
    }
}
