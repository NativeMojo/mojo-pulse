import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Check an app, installer or file before opening it. The third view of App Check.
struct AppCheckFile: View {
    let tabs: PKBar<AppWhere.Tab>
    @EnvironmentObject var router: PulseRouter
    @StateObject private var model = AppCheckModel()
    /// What was dropped or picked. For a disk image this is the image, while the
    /// report is about the app inside it.
    @State private var file: URL?
    @State private var dropping = false
    @State private var fullReport = false

    #if DEBUG
    /// Stands in for a real check in page previews.
    static var preview: AppCheckFacts?
    static var previewReport = false
    private var facts: AppCheckFacts { Self.preview ?? model.facts }
    private var phase: AppCheckModel.Phase { Self.preview == nil ? model.phase : .loaded }
    #else
    private var facts: AppCheckFacts { model.facts }
    private var phase: AppCheckModel.Phase { model.phase }
    #endif

    var body: some View {
        Group {
            switch phase {
            case .empty:
                start("checkmark.square", "Drop an app, installer or file here", "Pulse reads who made it, whether Apple approved it, and what it can access. It never opens the file.")
            case .failed:
                start("questionmark.square.dashed", "Pulse could not check that", "It can check apps, installers, disk images and single files. Folders, and files it cannot open, cannot be checked.")
            case .checking, .loaded:
                result
            }
        }
        .onDrop(of: [UTType.fileURL], isTargeted: $dropping, perform: drop)
        // Taken once: coming back to this page later starts empty, and the same
        // file can be sent here again.
        .onChange(of: router.checkURL, initial: true) { _, url in
            guard let url else { return }
            router.checkURL = nil
            check(url)
            #if DEBUG
            fullReport = Self.previewReport
            #endif
        }
    }

    // MARK: Nothing checked yet

    private func start(_ icon: String, _ title: String, _ text: String) -> some View {
        PKPage("App Check", "Check an app before you open it", flush: true, tabs: tabs) {
            VStack(alignment: .leading, spacing: 18) {
                PKEmpty(icon, title, text) {
                    HStack(spacing: 7) {
                        Button("Choose a file", action: choose).buttonStyle(.pkMain)
                        Menu("Pick a running app") {
                            ForEach(Self.runningApps(), id: \.url) { a in Button(a.name) { check(a.url) } }
                        }
                        .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.pk).fixedSize()
                    }
                }
                .frame(maxHeight: .infinity)
                .overlay(outline(dropping ? PK.sel : PK.edge))
                Text("The file stays on this Mac. For App Store apps, Pulse asks Apple who the seller is.").font(.system(size: 12)).foregroundStyle(PK.ink2)
            }
            .padding(.horizontal, 22).padding(.top, 18).padding(.bottom, 24)
        }
    }

    private func outline(_ color: Color) -> some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(color, style: StrokeStyle(lineWidth: 2, dash: [6, 4])).allowsHitTesting(false)
    }

    // MARK: Result

    private var result: some View {
        let facts = facts, banner = AppCheckSummary.banner(facts)
        return PKPage(facts.target?.displayName ?? file?.lastPathComponent ?? "App Check", AppCheckSummary.subtitle(facts), tabs: tabs) {
            PKTool("Check another", "checkmark.square") { model.reset(); file = nil }
            PKTool("Show in Finder", "folder") { if let file { NSWorkspace.shared.activateFileViewerSelecting([file]) } }.disabled(file == nil)
        } content: {
            PKBanner(banner.tone, banner.icon, banner.title, banner.text)
            PKColumns {
                rows("Who made it", AppCheckSummary.maker(facts))
                rows("What it can ask for", AppCheckSummary.access(facts))
            }
            PKCard {
                Button { fullReport = true } label: {
                    PKRow("Full report", last: true) {
                        Text("Signature, entitlements, hash")
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(PK.ink3).accessibilityHidden(true)
                    }
                }
                .buttonStyle(PKRowButtonStyle()).disabled(facts.verdict == nil)
            }
        }
        .overlay { if dropping { outline(PK.sel).padding(8) } }
        .sheet(isPresented: $fullReport) {
            VStack(spacing: 0) {
                AppCheckView(model: model).frame(width: 600, height: 620)
                Divider()
                HStack { Spacer(); Button("Done") { fullReport = false }.keyboardShortcut(.defaultAction) }.padding(12)
            }
        }
    }

    private func rows(_ title: String, _ rows: [AppCheckSummary.Row]) -> some View {
        PKSection(title) {
            PKCard {
                ForEach(rows) { r in
                    if let mark = r.mark {
                        PKRow(r.label, r.value, last: r.id == rows.last?.id) { icon(mark) }
                    } else {
                        PKRow(r.label, r.value, last: r.id == rows.last?.id)
                    }
                }
            }
            .accessibilityElement(children: .contain)
        }
    }

    @ViewBuilder private func icon(_ m: AppCheckSummary.Mark) -> some View {
        Group {
            switch m {
            case .good: Image(systemName: "checkmark").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(PK.green)
            case .bad: Image(systemName: "xmark").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(PK.red)
            case .unknown: Image(systemName: "questionmark.circle").font(.system(size: 14)).foregroundStyle(PK.ink3)
            case .waiting: Image(systemName: "ellipsis").font(.system(size: 11.5)).foregroundStyle(PK.ink3)
            }
        }
        .frame(width: 16).accessibilityHidden(true)
    }

    // MARK: Choosing what to check

    private func check(_ url: URL) { fullReport = false; file = url; model.check(url: url) }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Choose an app, installer, disk image or file to check"
        panel.begin { if $0 == .OK, let url = panel.url { check(url) } }
    }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        guard let p = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else { return false }
        p.loadItem(forTypeIdentifier: UTType.fileURL.identifier) { item, _ in
            guard let url = (item as? Data).flatMap({ URL(dataRepresentation: $0, relativeTo: nil) }) ?? item as? URL else { return }
            Task { @MainActor in check(url) }
        }
        return true
    }

    private static func runningApps() -> [(name: String, url: URL)] {
        var seen = Set<URL>()
        return NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
            .compactMap { app in app.bundleURL.map { (app.localizedName ?? $0.deletingPathExtension().lastPathComponent, $0) } }
            .filter { seen.insert($0.1).inserted }
            .sorted { $0.0.localizedCaseInsensitiveCompare($1.0) == .orderedAscending }
    }
}

// MARK: - What the page says

/// What is known so far. A part still being read is nil.
struct AppCheckFacts {
    var target: AppCheckTarget?
    var signing: AppCheckSigning?, integrity: AppCheckIntegrity?, gatekeeper: AppCheckGatekeeper?
    var caps: AppCheckCapabilities?, inside: AppCheckInside?, quarantine: AppCheckQuarantine?
    var verdict: AppCheckVerdict?, seller: AppStoreLookup.Outcome?, container: AppCheckContainer?
}
extension AppCheckModel {
    var facts: AppCheckFacts {
        AppCheckFacts(target: target, signing: signing, integrity: integrity, gatekeeper: gatekeeper, caps: caps, inside: inside,
                      quarantine: container?.quarantine ?? quarantine, verdict: verdict, seller: seller, container: container)
    }
}

/// The report in plain words. A part that could not be read says so; it never
/// counts as good.
enum AppCheckSummary {
    enum Mark { case good, bad, unknown, waiting }
    struct Row: Identifiable, Equatable { let label: String, value: String; var mark: Mark?; var id: String { label } }

    /// "In Downloads, 48 MB".
    static func subtitle(_ f: AppCheckFacts) -> String {
        guard let t = f.target else { return "Checking" }
        let place = f.container.map { "Inside \($0.fileName)" } ?? "In \(FileManager.default.displayName(atPath: t.url.deletingLastPathComponent().path))"
        let size = (f.inside?.bundleSizeBytes ?? t.flatSizeBytes).map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) }
        return [place, size].compactMap { $0 }.joined(separator: ", ")
    }

    static func noun(_ kind: AppCheckTarget.Kind) -> String {
        switch kind {
        case .app: "app"; case .dmg: "disk image"; case .pkg: "installer"; case .executable: "program"; case .script: "script"; case .other: "file"
        }
    }

    /// The signer without the team number: "311 Labs, LLC."
    static func maker(named who: String) -> String {
        guard who.hasSuffix(")"), let open = who.range(of: " (", options: .backwards) else { return who }
        return String(who[..<open.lowerBound])
    }

    /// Whether Apple looked at it before it was handed out. nil: macOS didn't say.
    static func checkedByApple(_ signing: AppCheckSigning, _ gatekeeper: AppCheckGatekeeper?) -> Bool? {
        switch signing.trust.label {
        case .apple, .macAppStore: return true
        default: break
        }
        if signing.trust.notarized || gatekeeper?.saysNotarized == true { return true }
        return gatekeeper?.accepted == nil ? nil : false
    }

    /// Whether someone put their name to it. codesign can't read an installer
    /// package's own signature, but macOS accepting it means it has one.
    static func signed(_ f: AppCheckFacts) -> Bool? {
        guard let s = f.signing else { return nil }
        switch s.trust.label {
        case .apple, .developerID, .macAppStore: return true
        case .adhoc: return false
        case .unsigned:
            guard f.target?.kind == .pkg else { return false }
            if f.gatekeeper?.accepted == true { return true }
            return f.gatekeeper?.sourceNote.localizedCaseInsensitiveContains("no usable signature") == true ? false : nil
        case .unknown: return nil
        }
    }

    static func maker(_ f: AppCheckFacts) -> [Row] {
        func waiting(_ label: String) -> Row { Row(label: label, value: "Checking", mark: .waiting) }
        var rows: [Row] = []

        let signedLabel = "Signed by its maker"
        if let s = f.signing, !(f.target?.kind == .pkg && f.gatekeeper == nil) {
            switch (signed(f), s.trust.label) {
            case (true?, .apple): rows.append(Row(label: signedLabel, value: "Yes, Apple", mark: .good))
            case (true?, .developerID(let who)): rows.append(Row(label: signedLabel, value: "Yes, \(maker(named: who))", mark: .good))
            case (true?, .macAppStore): rows.append(Row(label: signedLabel, value: "Yes, through the App Store", mark: .good))
            case (true?, _): rows.append(Row(label: signedLabel, value: "Yes", mark: .good))
            case (false?, _): rows.append(Row(label: signedLabel, value: "No", mark: .bad))
            case (nil, _): rows.append(Row(label: signedLabel, value: "Not known", mark: .unknown))
            }
        } else { rows.append(waiting(signedLabel)) }

        let changedLabel = "Changed since it was signed"
        if let i = f.integrity, let s = f.signing {
            switch i.intact {
            case true?: rows.append(Row(label: changedLabel, value: "No", mark: .good))
            case false?: rows.append(Row(label: changedLabel, value: "Yes", mark: .bad))
            case nil: rows.append(Row(label: changedLabel, value: s.trust.label == .unsigned && f.target?.kind != .pkg ? "Not signed" : "Not known", mark: .unknown))
            }
        } else { rows.append(waiting(changedLabel)) }

        let appleLabel = "Checked by Apple"
        if let s = f.signing, let g = f.gatekeeper {
            switch checkedByApple(s, g) {
            case true?: rows.append(Row(label: appleLabel, value: "Yes", mark: .good))
            case false?: rows.append(Row(label: appleLabel, value: "No", mark: .bad))
            case nil: rows.append(Row(label: appleLabel, value: "Not known", mark: .unknown))
            }
        } else { rows.append(waiting(appleLabel)) }

        let storeLabel = "On the App Store"
        switch (f.signing?.trust.label, f.seller) {
        case (nil, _): rows.append(waiting(storeLabel))
        case (.macAppStore?, .found(_, let seller)?): rows.append(Row(label: storeLabel, value: "Yes, sold by \(seller)", mark: .good))
        case (.macAppStore?, .notFound?): rows.append(Row(label: storeLabel, value: "Not listed", mark: .unknown))
        case (.macAppStore?, .failed?): rows.append(Row(label: storeLabel, value: "Apple did not answer", mark: .unknown))
        case (.macAppStore?, nil): rows.append(Row(label: storeLabel, value: "Asking Apple", mark: .waiting))
        case (.apple?, _): rows.append(Row(label: storeLabel, value: "Comes with macOS", mark: .unknown))
        // Pulse only asks Apple about apps the store signed, so for the rest it
        // can't say whether they are listed.
        default: rows.append(Row(label: storeLabel, value: "Not checked", mark: .unknown))
        }
        return rows
    }

    static func access(_ f: AppCheckFacts) -> [Row] {
        let labels = ["Camera and microphone", "Files in Downloads and Desktop", "Control other apps", "Runs at login"]
        guard let t = f.target, let caps = f.caps, let inside = f.inside else { return labels.map { Row(label: $0, value: "Checking") } }
        guard t.kind == .app else { return labels.map { Row(label: $0, value: "Not known") } }
        func has(_ name: String) -> Bool { caps.entries.contains { $0.name.hasPrefix(name) } }

        let media = switch (has("Camera"), has("Microphone")) {
        case (true, true): "May ask"
        case (true, false): "May ask for the camera"
        case (false, true): "May ask for the microphone"
        case (false, false): "No"
        }
        // Without a sandbox any app may ask for these folders, declared or not.
        let files = caps.sandboxed != true || has("Downloads") || has("Desktop") ? "May ask" : "Only files you pick"
        return [
            Row(label: labels[0], value: media),
            Row(label: labels[1], value: files),
            // Accessibility control and login items can be asked for later
            // without being declared, so their absence is not a "No".
            Row(label: labels[2], value: has("Automation") ? "May ask" : "Does not say"),
            Row(label: labels[3], value: inside.loginItems > 0 ? "It can" : "No sign of it"),
        ]
    }

    // MARK: The answer

    static func banner(_ f: AppCheckFacts) -> (tone: PKTone, icon: String, title: String, text: String) {
        guard let t = f.target, let s = f.signing, let g = f.gatekeeper, let i = f.integrity, let v = f.verdict else {
            return (.neutral, "magnifyingglass", "Checking", "Pulse is reading the file. It does not open it.")
        }
        let thing = noun(t.kind), apple = checkedByApple(s, g), know = "Open it only if you know who sent it to you."
        switch v.tier {
        case .risky:
            let name = t.displayName.replacingOccurrences(of: ".app", with: "")
            if let brand = TrustEvaluator.impersonatedBrand(name: name, info: s.trust, path: t.checkPath) {
                return (.serious, "xmark.shield", "This is not the real \(brand)", "It uses that name, but its maker did not sign it. Do not open it.")
            }
            if i.intact == false { return (.serious, "xmark.shield", "Do not open this \(thing)", "It was changed after its maker signed it.") }
            if ProcessPosture.quickFlags(path: t.checkPath, name: t.displayName).contains(where: { $0.id == "uni" }) {
                return (.serious, "xmark.shield", "Do not open this \(thing)", "Its name has hidden characters, a trick to make it look like something else.")
            }
            var why = "Nobody signed it"
            let asks = f.caps?.entries.filter(\.sensitive) ?? []
            if asks.count >= 2 { why += ", and it can ask for \(asks.prefix(2).map { word($0.name) }.joined(separator: " and "))" }
            else if f.quarantine?.approved == false { why += ", and it was just downloaded" }
            return (.serious, "exclamationmark.triangle", "Think twice about this \(thing)", "\(why). \(know)")
        case .caution:
            let why: String
            switch (signed(f), apple) {
            case (true?, true?): why = "Apple has checked it, but Pulse could not tell who made it."
            case (true?, false?): why = "Apple has not checked it."
            case (true?, nil): why = "macOS did not say whether Apple checked it."
            case (false?, _) where t.kind == .dmg: why = "It is not signed, and Pulse could not look at an app inside."
            case (false?, true?): why = "It does not say who made it."
            case (false?, _): why = "Nobody signed it, and Apple has not checked it."
            case (nil, _): why = "Pulse could not tell who signed it."
            }
            return (.watch, "exclamationmark.triangle", "Be careful with this \(thing)", "\(why) \(know)")
        case .trustworthy:
            let who: String
            switch s.trust.label {
            case .apple: who = "Apple made it"
            case .macAppStore: who = "It comes from the App Store"
            case .developerID(let name): who = "\(maker(named: name)) signed it and Apple checked it".replacingOccurrences(of: ".. ", with: ". ")
            default: who = "It is signed"
            }
            guard i.intact == true else {
                return (.neutral, "questionmark.circle", "Not everything could be checked", "\(who). Pulse could not tell whether it was changed since.")
            }
            return (.ok, "checkmark.shield", "Nothing bad found in this \(thing)", "\(who), and it has not been changed since.")
        }
    }

    private static func word(_ access: String) -> String {
        switch access {
        case "Camera": "your camera"; case "Microphone": "your microphone"; case "Contacts": "your contacts"; case "Calendars": "your calendars"; case "Photos": "your photos"
        case "Automation (controls other apps)": "control of other apps"; case "System administration": "admin rights"
        default: access.hasPrefix("Location") ? "your location" : access.lowercased()
        }
    }
}
