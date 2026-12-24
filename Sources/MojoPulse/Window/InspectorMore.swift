import AppKit
import SwiftUI

/// Everything else about one program: where it lives, who signed it, and what it has open.
struct InspectorMore: View {
    @ObservedObject var model: ProcessInspectorModel
    let router: PulseRouter
    @State private var opened: Set<Part> = []
    @State private var files: (openFiles: [OpenFile], modules: [String])?
    @State private var env: [(key: String, value: String)]?
    @State private var plist: [(label: String, value: String)]?
    @State private var integrity: (ok: Bool, message: String)?
    @State private var checkingIntegrity = false
    @State private var seller: AppStoreLookup.Outcome?
    @State private var checkingSeller = false

    enum Part: String, CaseIterable { case files = "Open files", libraries = "Loaded libraries", env = "Environment", plist = "App details" }

    private var path: String { model.detail?.path ?? model.target.path }
    private var onDisk: Bool { path.hasPrefix("/") }

    var body: some View {
        PKSection("About") {
            PKCard {
                PKRow("Runs from", sub: path) { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }.buttonStyle(.pk).disabled(!onDisk) }.textSelection(.enabled)
                PKRow("Process ID", String(model.target.pid))
                PKRow("Started", model.detail.map { InspectorText.started($0.started) } ?? "Reading")
                PKRow("Started by", model.detail.map(InspectorText.startedBy) ?? "Reading")
                PKRow("First seen by Pulse", InspectorText.firstSeen(model.firstSeen, known: model.firstSeenKnown))
                PKRow("Not sure what it is?", sub: "Searches Google for its name.", last: true) { Button("Search the web") { WebLookup.search("\(model.target.name) mac app process") }.buttonStyle(.pk) }
            }
        }
        PKSection("Who made it") {
            PKCard {
                PKRow("Signed by", InspectorText.signedBy(model.trust))
                PKRow("Approved by Apple", InspectorText.approved(model.trust))
                ForEach(model.posture) { f in PKRow(f.title, sub: InspectorText.posture(f)) { PKTile(f.isWarning ? "exclamationmark.triangle" : "info.circle", f.isWarning ? .watch : .neutral) } trail: { EmptyView() } }
                if model.trust?.label == .macAppStore, let id = model.bundleID {
                    PKRow("App Store listing", sub: InspectorText.listing(seller, checking: checkingSeller)) { Button("Check seller") { checkSeller(id) }.buttonStyle(.pk).disabled(checkingSeller) }
                }
                PKRow("Unchanged since it was signed", sub: checkingIntegrity ? "Checking" : integrity.map { InspectorText.integrity(ok: $0.ok, message: $0.message) } ?? "Not checked yet. Compares the program on disk with its signature.") { Button("Check") { checkIntegrity() }.buttonStyle(.pk).disabled(checkingIntegrity || !onDisk) }
                if let key = model.trustKey, model.trust?.label.isElevated == true || model.trustedByUser {
                    PKRow(model.trustedByUser ? "You trust this program" : "Do you know this program?", sub: model.trustedByUser ? "" : "Pulse stops pointing it out once you trust it.") {
                        Button(model.trustedByUser ? "Stop trusting" : "Trust it") { TrustBaselineStore().setTrusted(key, !model.trustedByUser); model.trustedByUser.toggle() }.buttonStyle(.pk)
                    }
                }
                PKRow("Full report", sub: "Signing, approval, and what it asked to access.", last: true) { Button("Open in App Check") { openAppCheck() }.buttonStyle(.pk).disabled(!onDisk) }
            }
        }
        PKSection("What it has open") {
            PKCard {
                ForEach(Part.allCases, id: \.self) { part in
                    let open = opened.contains(part), last = part == Part.allCases.last
                    Button { if open { opened.remove(part) } else { opened.insert(part); load(part) } } label: {
                        PKRow(part.rawValue, last: last && !open) { if let n = count(part) { Text(n.formatted()) }; PKIcon(open ? "chevron.down" : "chevron.right", size: 10).foregroundStyle(PK.ink3) }
                    }
                    .buttonStyle(PKRowButtonStyle()).accessibilityValue(open ? "Open" : "Closed")
                    if open { list(part) }
                }
            }
        }
        .onChange(of: model.target.pid) { opened = []; files = nil; env = nil; plist = nil; integrity = nil; checkingIntegrity = false; seller = nil; checkingSeller = false }
    }

    // MARK: Lists

    private func count(_ p: Part) -> Int? { switch p { case .files: files?.openFiles.count; case .libraries: files?.modules.count; case .env: env?.count; case .plist: plist?.count } }

    @ViewBuilder private func list(_ p: Part) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            switch p {
            case .files:
                if let f = files?.openFiles { if f.isEmpty { InspectorNote("None that macOS lets Pulse see.") }; ForEach(f) { line($0.name) } } else { InspectorNote("Reading") }
            case .libraries:
                if let m = files?.modules { if m.isEmpty { InspectorNote("None that macOS lets Pulse see.") }; ForEach(m, id: \.self) { line($0) } } else { InspectorNote("Reading") }
            case .env:
                if let e = env { if e.isEmpty { InspectorNote("macOS only shows these for your own programs.") }; ForEach(e, id: \.key) { line("\($0.key) = \($0.value)") } } else { InspectorNote("Reading") }
            case .plist:
                if let i = plist { if i.isEmpty { InspectorNote("This program has no app details.") }; ForEach(i, id: \.label) { line("\($0.label): \($0.value)", mono: false) } } else { InspectorNote("Reading") }
            }
        }
        .padding(.vertical, 6).background(PK.bg.opacity(0.6)).overlay(alignment: .bottom) { if p != Part.allCases.last { Rectangle().fill(PK.line).frame(height: 1) } }
    }

    private func line(_ text: String, mono: Bool = true) -> some View {
        Text(text).font(mono ? .system(size: 11.5, design: .monospaced) : .system(size: 12.5)).foregroundStyle(PK.ink2).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            .padding(.horizontal, 14).padding(.vertical, 3).frame(maxWidth: .infinity, alignment: .leading).help(text)
    }

    private func load(_ p: Part) {
        let pid = model.target.pid, path = path
        Task {
            switch p {
            case .files, .libraries:
                guard files == nil else { return }
                let r = await Task.detached(priority: .userInitiated) { ProcessFiles.fetch(pid: pid) }.value
                if pid == model.target.pid { files = r }
            case .env:
                guard env == nil else { return }
                let r = await Task.detached(priority: .userInitiated) { ProcessEnvironment.fetch(pid: pid) }.value
                if pid == model.target.pid { env = r }
            case .plist:
                guard plist == nil else { return }
                let r = await Task.detached(priority: .userInitiated) { ProcessInfoPlist.read(executablePath: path) }.value
                if pid == model.target.pid { plist = r }
            }
        }
    }

    // MARK: Checks

    private func checkIntegrity() {
        let pid = model.target.pid, path = path
        checkingIntegrity = true; integrity = nil
        Task {
            let r = await Task.detached(priority: .userInitiated) { ProcessPosture.verifyIntegrity(path: path) }.value
            if pid == model.target.pid { integrity = r; checkingIntegrity = false }
        }
    }

    private func checkSeller(_ id: String) {
        let pid = model.target.pid
        checkingSeller = true; seller = nil
        Task { let r = await AppStoreLookup.verify(bundleID: id); if pid == model.target.pid { seller = r; checkingSeller = false } }
    }

    private func openAppCheck() {
        let url = AppBundle.bundleURL(forExecutable: path) ?? URL(fileURLWithPath: path)
        // Back returns to the program on screen, which may be a part of the one first opened.
        var from = router.here; from.inspect = model.target
        router.open(.appCheck, from: from) { $0.checkURL = url }
    }
}
