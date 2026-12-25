import Foundation
import CryptoKit

// App Check: read a file's trust signals WITHOUT launching it — who signed
// it, what Apple's checks say, what it can ask for, what's inside, and where
// its code points on the network. The same report doubles as the trust lens
// for a *running* app (live overlay added by the view model).
//
// Everything here is unprivileged, on-device, and read-only. Deliberate
// constraints, learned the hard way elsewhere in Pulse:
//   - `strings`/`otool`/`lipo` are Xcode CLT shims that don't exist on end-
//     user Macs — the Mach-O and domain readers are native Swift instead.
//   - `codesign`/`spctl`/`pkgutil`/`hdiutil` are stock macOS and fine to
//     shell out to (same pattern as ProcessTrust / SecurityCollector).
//   - The verdict follows the Trust Engine's combination rule: red is
//     reserved for signal COMBOS (or the always-strong impersonation /
//     hidden-characters cases); a lone unsigned dev tool reads amber.

// MARK: - Target

/// What the user pointed App Check at, resolved enough to route the readers.
struct AppCheckTarget: Sendable, Equatable {
    enum Kind: String, Sendable {
        case app = "App"
        case dmg = "Disk image"
        case pkg = "Installer"
        case executable = "Executable"
        case script = "Script"
        case other = "File"
    }

    let url: URL               // what was dropped/picked (bundle root for apps)
    let kind: Kind
    let displayName: String
    /// The main binary codesign/hashing/Mach-O readers operate on: the
    /// bundle's CFBundleExecutable for apps, the file itself otherwise.
    let executableURL: URL?
    let bundleID: String?
    let version: String?
    /// Flat file size for dmg/pkg/executables; nil for bundles (computed in
    /// the Inside section walk instead, so huge apps don't block resolve).
    let flatSizeBytes: UInt64?

    var isBundle: Bool { kind == .app }
    /// Path whose *name* the impersonation/hidden-character checks look at.
    var checkPath: String { url.path }
}

// MARK: - Report sections

struct AppCheckSigning: Sendable, Equatable {
    let trust: TrustInfo          // signer class, team, hardened runtime, stapled ticket
    let chain: [String]           // Authority= lines, leaf first
    let signedOn: String?         // codesign Timestamp= (authoritative, from Apple's TSA)
    let identifier: String?       // Identifier= from the signature itself
}

struct AppCheckIntegrity: Sendable, Equatable {
    /// nil = couldn't run the check; true = every sealed file matches disk.
    let intact: Bool?
    let detail: String
}

struct AppCheckGatekeeper: Sendable, Equatable {
    /// nil = assessment unavailable (spctl missing/timed out).
    let accepted: Bool?
    let sourceNote: String        // "Notarized Developer ID", "no usable signature", …

    /// "Unnotarized Developer ID" holds the word too, and means the opposite.
    var saysNotarized: Bool {
        let note = sourceNote.lowercased()
        return note.contains("notarized") && !note.contains("unnotarized")
    }
}

struct AppCheckQuarantine: Sendable, Equatable {
    let agent: String?            // "Safari", "Brave Browser"…
    let sourceHost: String?       // host of the download URL when recorded
    let when: Date?
    let approved: Bool            // user already passed the first-open check
}

struct AppCheckPrivacyEntry: Sendable, Equatable, Identifiable {
    let name: String              // "Camera"
    let reason: String?           // the app's own usage string, verbatim
    let sensitive: Bool           // counts toward the "grabby" combo signal
    var id: String { name }
}

struct AppCheckCapabilities: Sendable, Equatable {
    let entries: [AppCheckPrivacyEntry]
    /// nil = no signature to read entitlements from (unsigned code).
    let sandboxed: Bool?
    /// Sandbox network entitlements, only meaningful when sandboxed == true.
    let networkClient: Bool
    let networkServer: Bool
}

struct AppCheckInside: Sendable, Equatable {
    let architectures: [String]   // "Apple Silicon", "Intel"
    let techStack: String?        // "Electron", "Native (Swift/Obj-C)", …
    let frameworks: [String]      // top-level framework names, trimmed
    let xpcServices: Int
    let appExtensions: Int
    let loginItems: Int
    let privilegedHelpers: Int
    let bundleSizeBytes: UInt64?
}

struct AppCheckNetworkInfo: Sendable, Equatable {
    let accessNote: String        // "Not sandboxed — full network access", …
    let domains: [(domain: String, hits: Int)]
    let scannedBytes: UInt64
    let truncated: Bool           // hit the scan cap — list may be partial

    static func == (l: Self, r: Self) -> Bool {
        l.accessNote == r.accessNote && l.scannedBytes == r.scannedBytes
            && l.truncated == r.truncated && l.domains.map(\.domain) == r.domains.map(\.domain)
    }
}

struct AppCheckRunning: Sendable, Equatable {
    let pid: Int
    let started: String           // ps lstart, human enough
    let connections: [Connection]
}

/// The disk image a payload report came from — shown as context, never as
/// the verdict driver.
struct AppCheckContainer: Sendable, Equatable {
    let fileName: String          // "Affinity.dmg"
    let sizeBytes: UInt64?
    let imageSigner: String       // TrustLabel.display for the image itself
    let quarantine: AppCheckQuarantine?
}

// MARK: - Verdict

enum AppCheckTier: Sendable, Equatable {
    case trustworthy, caution, risky

    var pill: String {
        switch self {
        case .trustworthy: return "Looks trustworthy"
        case .caution: return "Open with care"
        case .risky: return "Think twice"
        }
    }
}

/// One row in the Overview's "Why" list. `tab` names the depth tab the row
/// links to (must match the segmented control's titles).
struct AppCheckReason: Sendable, Equatable, Identifiable {
    enum Weight: Sendable { case good, info, warn, bad }
    let weight: Weight
    let text: String
    let tab: String?
    var id: String { text }
}

struct AppCheckVerdict: Sendable, Equatable {
    let tier: AppCheckTier
    let sentence: String
    let reasons: [AppCheckReason]
    let chips: [(label: String, weight: AppCheckReason.Weight)]

    static func == (l: Self, r: Self) -> Bool {
        l.tier == r.tier && l.sentence == r.sentence && l.reasons == r.reasons
            && l.chips.map(\.label) == r.chips.map(\.label)
    }
}

// MARK: - Engine

/// Blocking readers, one per report section — call off the main actor and
/// publish results as they land (App Trust-style progressive fill). Each is
/// independent so a slow check (spctl's online revocation lookup) never
/// holds up the cheap ones.
enum AppCheckEngine {

    // MARK: Resolve

    static func resolve(url raw: URL) -> AppCheckTarget? {
        let url = raw.standardizedFileURL
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return nil }

        let ext = url.pathExtension.lowercased()
        let name = url.lastPathComponent

        if isDir.boolValue, ext == "app" {
            let bundle = Bundle(url: url)
            let info = bundle?.infoDictionary
            let execName = (info?["CFBundleExecutable"] as? String) ?? url.deletingPathExtension().lastPathComponent
            let execURL = url.appendingPathComponent("Contents/MacOS/\(execName)")
            return AppCheckTarget(
                url: url,
                kind: .app,
                displayName: name,
                executableURL: fm.fileExists(atPath: execURL.path) ? execURL : nil,
                bundleID: bundle?.bundleIdentifier,
                version: (info?["CFBundleShortVersionString"] as? String) ?? (info?["CFBundleVersion"] as? String),
                flatSizeBytes: nil
            )
        }

        // Anything else is a flat file (a dropped folder that isn't an app
        // bundle isn't checkable — refuse rather than pretend).
        guard !isDir.boolValue else { return nil }
        let size = (try? fm.attributesOfItem(atPath: url.path)[.size] as? UInt64) ?? nil

        let kind: AppCheckTarget.Kind
        switch ext {
        case "dmg": kind = .dmg
        case "pkg", "mpkg": kind = .pkg
        default:
            if fm.isExecutableFile(atPath: url.path) {
                kind = hasShebang(url) ? .script : .executable
            } else {
                kind = .other
            }
        }
        return AppCheckTarget(
            url: url,
            kind: kind,
            displayName: name,
            executableURL: (kind == .executable || kind == .script) ? url : nil,
            bundleID: nil,
            version: nil,
            flatSizeBytes: size
        )
    }

    private static func hasShebang(_ url: URL) -> Bool {
        guard let fh = try? FileHandle(forReadingFrom: url),
              let head = try? fh.read(upToCount: 2) else { return false }
        try? fh.close()
        return head == Data([0x23, 0x21])   // "#!"
    }

    // MARK: Signing

    /// The path codesign reads for this target: the bundle root for apps
    /// (validates the whole seal), the file itself otherwise. dmg/pkg files
    /// can carry embedded signatures too — codesign reports them fine.
    private static func codesignPath(_ t: AppCheckTarget) -> String { t.url.path }

    static func signing(_ t: AppCheckTarget) -> AppCheckSigning {
        let trust = ProcessTrust.evaluate(path: codesignPath(t))
        // One extra -dvvv pass for the fields ProcessTrust doesn't keep
        // (certificate chain, signing time, signature's own identifier).
        var chain: [String] = []
        var signedOn: String?
        var identifier: String?
        if let out = runMerged("/usr/bin/codesign", ["-dvvv", codesignPath(t)]) {
            for line in out.split(separator: "\n") {
                if line.hasPrefix("Authority=") {
                    chain.append(String(line.dropFirst("Authority=".count)))
                } else if line.hasPrefix("Timestamp=") {
                    signedOn = String(line.dropFirst("Timestamp=".count))
                } else if line.hasPrefix("Identifier="), identifier == nil {
                    identifier = String(line.dropFirst("Identifier=".count))
                }
            }
        }
        return AppCheckSigning(trust: trust, chain: chain, signedOn: signedOn, identifier: identifier)
    }

    // MARK: Integrity (the on-demand hash walk ProcessTrust skips)

    static func integrity(_ t: AppCheckTarget) -> AppCheckIntegrity {
        // Unsigned code has no seal to verify against — report that honestly
        // instead of a meaningless failure.
        let trust = ProcessTrust.evaluate(path: codesignPath(t))
        if trust.label == .unsigned {
            return AppCheckIntegrity(intact: nil, detail: "No signature — integrity can't be verified.")
        }
        guard let out = runMerged("/usr/bin/codesign", ["--verify", "--strict", codesignPath(t)], timeout: 30) else {
            return AppCheckIntegrity(intact: nil, detail: "Couldn't run the check.")
        }
        if out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return AppCheckIntegrity(intact: true, detail: "Intact — matches every file on disk.")
        }
        if out.contains("modified") || out.contains("invalid") {
            return AppCheckIntegrity(intact: false, detail: "Changed since it was signed.")
        }
        return AppCheckIntegrity(intact: nil, detail: out.split(separator: "\n").last.map(String.init) ?? "Unclear result.")
    }

    // MARK: Gatekeeper

    static func gatekeeper(_ t: AppCheckTarget) -> AppCheckGatekeeper {
        let type: String
        switch t.kind {
        case .pkg: type = "install"
        case .dmg: type = "open"
        default: type = "exec"
        }
        var args = ["--assess", "--type", type, "--verbose=2", t.url.path]
        if t.kind == .dmg { args.insert(contentsOf: ["--context", "context:primary-signature"], at: 1) }
        // spctl may consult Apple for revocation — give it room, then give up.
        guard let out = runMerged("/usr/sbin/spctl", args, timeout: 20) else {
            return AppCheckGatekeeper(accepted: nil, sourceNote: "Assessment unavailable.")
        }
        let accepted = out.contains(": accepted")
        let rejected = out.contains(": rejected")
        var note = ""
        if let src = out.split(separator: "\n").first(where: { $0.hasPrefix("source=") }) {
            note = String(src.dropFirst("source=".count))
        }
        if !accepted && !rejected {
            return AppCheckGatekeeper(accepted: nil, sourceNote: note.isEmpty ? "Assessment unavailable." : note)
        }
        return AppCheckGatekeeper(accepted: accepted, sourceNote: note)
    }

    // MARK: Quarantine

    static func quarantine(_ t: AppCheckTarget) -> AppCheckQuarantine? {
        quarantineInfo(url: t.url)
    }

    /// URL-direct variant, shared with the Downloads watcher (which decides
    /// whether to offer a report long before any target is resolved).
    static func quarantineInfo(url: URL) -> AppCheckQuarantine? {
        guard let values = try? url.resourceValues(forKeys: [.quarantinePropertiesKey]),
              let props = values.quarantineProperties else { return nil }
        let agent = props[kLSQuarantineAgentNameKey as String] as? String
        let when = props[kLSQuarantineTimeStampKey as String] as? Date
        let host = (props[kLSQuarantineDataURLKey as String] as? URL)?.host
            ?? (props[kLSQuarantineDataURLKey as String] as? String).flatMap { URL(string: $0)?.host }

        // The raw xattr's first field is a hex flag word; 0x0040 marks
        // "user approved" (the first-open check already ran and passed).
        var approved = false
        if let raw = xattrString(path: url.path, name: "com.apple.quarantine"),
           let flagsHex = raw.split(separator: ";").first,
           let flags = UInt32(flagsHex, radix: 16) {
            approved = flags & 0x0040 != 0
        }
        return AppCheckQuarantine(agent: agent, sourceHost: host, when: when, approved: approved)
    }

    private static func xattrString(path: String, name: String) -> String? {
        let len = getxattr(path, name, nil, 0, 0, 0)
        guard len > 0 else { return nil }
        var buf = [UInt8](repeating: 0, count: len)
        guard getxattr(path, name, &buf, len, 0, 0) == len else { return nil }
        return String(bytes: buf, encoding: .utf8)
    }

    // MARK: Privacy / capabilities

    /// Curated map of Info.plist usage-description keys → the access they
    /// unlock. These are the app's own DECLARATIONS (what it may someday ask
    /// for) — macOS still prompts the user at first use. `sensitive` feeds
    /// the grabby-combo verdict signal.
    private static let usageKeys: [(key: String, name: String, sensitive: Bool)] = [
        ("NSCameraUsageDescription", "Camera", true),
        ("NSMicrophoneUsageDescription", "Microphone", true),
        ("NSLocationUsageDescription", "Location", true),
        ("NSLocationWhenInUseUsageDescription", "Location", true),
        ("NSLocationAlwaysAndWhenInUseUsageDescription", "Location (always)", true),
        ("NSContactsUsageDescription", "Contacts", true),
        ("NSCalendarsUsageDescription", "Calendars", true),
        ("NSRemindersUsageDescription", "Reminders", false),
        ("NSPhotoLibraryUsageDescription", "Photos", true),
        ("NSAppleEventsUsageDescription", "Automation (controls other apps)", true),
        ("NSSystemAdministrationUsageDescription", "System administration", true),
        ("NSLocalNetworkUsageDescription", "Local network", false),
        ("NSBluetoothAlwaysUsageDescription", "Bluetooth", false),
        ("NSSpeechRecognitionUsageDescription", "Speech recognition", false),
        ("NSDesktopFolderUsageDescription", "Desktop folder", false),
        ("NSDocumentsFolderUsageDescription", "Documents folder", false),
        ("NSDownloadsFolderUsageDescription", "Downloads folder", false)
    ]

    static func capabilities(_ t: AppCheckTarget) -> AppCheckCapabilities {
        var entries: [AppCheckPrivacyEntry] = []
        var seen = Set<String>()

        if t.kind == .app, let info = Bundle(url: t.url)?.infoDictionary {
            for row in usageKeys {
                guard let reason = info[row.key] as? String, seen.insert(row.name).inserted else { continue }
                entries.append(AppCheckPrivacyEntry(
                    name: row.name,
                    reason: reason.isEmpty ? nil : reason,
                    sensitive: row.sensitive
                ))
            }
        }

        // Entitlements come from the signature (unsigned code has none).
        var sandboxed: Bool?
        var netClient = false, netServer = false
        if let ents = entitlements(t) {
            sandboxed = (ents["com.apple.security.app-sandbox"] as? Bool) ?? false
            netClient = (ents["com.apple.security.network.client"] as? Bool) ?? false
            netServer = (ents["com.apple.security.network.server"] as? Bool) ?? false
            let entMap: [(String, String, Bool)] = [
                ("com.apple.security.device.camera", "Camera", true),
                ("com.apple.security.device.audio-input", "Microphone", true),
                ("com.apple.security.personal-information.location", "Location", true),
                ("com.apple.security.personal-information.addressbook", "Contacts", true),
                ("com.apple.security.personal-information.calendars", "Calendars", true),
                ("com.apple.security.personal-information.photos-library", "Photos", true),
                ("com.apple.security.automation.apple-events", "Automation (controls other apps)", true),
                ("com.apple.security.files.downloads.read-write", "Downloads folder", false)
            ]
            for (key, name, sensitive) in entMap {
                guard (ents[key] as? Bool) == true, seen.insert(name).inserted else { continue }
                entries.append(AppCheckPrivacyEntry(name: name, reason: nil, sensitive: sensitive))
            }
        }

        return AppCheckCapabilities(
            entries: entries.sorted { ($0.sensitive ? 0 : 1, $0.name) < ($1.sensitive ? 0 : 1, $1.name) },
            sandboxed: sandboxed,
            networkClient: netClient,
            networkServer: netServer
        )
    }

    private static func entitlements(_ t: AppCheckTarget) -> [String: Any]? {
        guard let out = runMergedData("/usr/bin/codesign", ["-d", "--entitlements", "-", "--xml", codesignPath(t)]),
              !out.isEmpty else { return nil }
        // codesign may prepend a status line on stderr; find the plist start.
        guard let start = out.range(of: Data("<?xml".utf8))?.lowerBound
                ?? out.range(of: Data("bplist".utf8))?.lowerBound else { return nil }
        let plistData = out[start...]
        return (try? PropertyListSerialization.propertyList(from: plistData, format: nil)) as? [String: Any]
    }

    // MARK: Inside the bundle

    /// Framework-name → friendly stack label. Checked in order; first hit
    /// wins. A miss just means "no tech row", never a wrong claim.
    private static let techMarkers: [(marker: String, label: String)] = [
        ("Electron Framework", "Electron"),
        ("Chromium Embedded Framework", "Chromium (CEF)"),
        ("FlutterMacOS", "Flutter"),
        ("Flutter", "Flutter"),
        ("React Native", "React Native"),
        ("Python", "Python"),
        ("Mono", ".NET / Mono"),
        ("UnityPlayer", "Unity"),
        ("UE4", "Unreal Engine"),
        ("UnrealEngine", "Unreal Engine"),
        ("Qt", "Qt"),
        ("libwx", "wxWidgets"),
        ("Tauri", "Tauri")
    ]

    static func inside(_ t: AppCheckTarget) -> AppCheckInside {
        let fm = FileManager.default
        var frameworks: [String] = []
        var xpc = 0, appex = 0, login = 0, helpers = 0
        var tech: String?

        if t.kind == .app {
            let contents = t.url.appendingPathComponent("Contents")
            let fwDir = contents.appendingPathComponent("Frameworks")
            if let items = try? fm.contentsOfDirectory(atPath: fwDir.path) {
                frameworks = items
                    .filter { $0.hasSuffix(".framework") }
                    .map { String($0.dropLast(".framework".count)) }
                    .sorted()
                for m in techMarkers where tech == nil {
                    if items.contains(where: { $0.contains(m.marker) }) { tech = m.label }
                }
                // Electron's other tell: the packed JS archive.
                if tech == nil,
                   fm.fileExists(atPath: contents.appendingPathComponent("Resources/app.asar").path) {
                    tech = "Electron"
                }
            }
            func count(_ sub: String, suffix: String) -> Int {
                ((try? fm.contentsOfDirectory(atPath: contents.appendingPathComponent(sub).path)) ?? [])
                    .filter { $0.hasSuffix(suffix) }.count
            }
            xpc = count("XPCServices", suffix: ".xpc")
            appex = count("PlugIns", suffix: ".appex")
            login = count("Library/LoginItems", suffix: ".app")
            helpers = ((try? fm.contentsOfDirectory(atPath: contents.appendingPathComponent("Library/LaunchServices").path)) ?? []).count
            if tech == nil { tech = "Native (Swift / Objective-C)" }
        }

        return AppCheckInside(
            architectures: t.executableURL.map(architectures) ?? [],
            techStack: tech,
            frameworks: frameworks,
            xpcServices: xpc,
            appExtensions: appex,
            loginItems: login,
            privilegedHelpers: helpers,
            bundleSizeBytes: t.isBundle ? directorySize(t.url) : t.flatSizeBytes
        )
    }

    /// Native Mach-O / fat header read — `lipo` is a CLT shim end users
    /// don't have. Only the first 4 KB is touched.
    static func architectures(of execURL: URL) -> [String] {
        guard let fh = try? FileHandle(forReadingFrom: execURL),
              let data = try? fh.read(upToCount: 4096), data.count >= 8 else { return [] }
        try? fh.close()
        let b = [UInt8](data)
        func be32(_ o: Int) -> UInt32 {
            (UInt32(b[o]) << 24) | (UInt32(b[o+1]) << 16) | (UInt32(b[o+2]) << 8) | UInt32(b[o+3])
        }
        func le32(_ o: Int) -> UInt32 {
            (UInt32(b[o+3]) << 24) | (UInt32(b[o+2]) << 16) | (UInt32(b[o+1]) << 8) | UInt32(b[o])
        }
        func name(_ cputype: UInt32) -> String? {
            switch cputype {
            case 0x0100000C: return "Apple Silicon"
            case 0x01000007: return "Intel"
            case 0x0000000C: return "ARM (32-bit)"
            case 0x00000007: return "Intel (32-bit)"
            default: return nil
            }
        }
        let magicBE = be32(0)
        var out: [String] = []
        switch magicBE {
        case 0xCAFEBABE, 0xCAFEBABF:                       // fat, big-endian header
            let entrySize = magicBE == 0xCAFEBABE ? 20 : 32
            let count = Int(be32(4))
            for i in 0..<min(count, 8) {
                let off = 8 + i * entrySize
                guard off + 4 <= b.count else { break }
                if let n = name(be32(off)), !out.contains(n) { out.append(n) }
            }
        case 0xFEEDFACF, 0xFEEDFACE:                       // thin, stored big-endian? (rare)
            if let n = name(be32(4)) { out.append(n) }
        default:
            let magicLE = le32(0)
            if magicLE == 0xFEEDFACF || magicLE == 0xFEEDFACE {   // thin, little-endian (the normal case)
                if let n = name(le32(4)) { out.append(n) }
            }
        }
        return out
    }

    private static func directorySize(_ url: URL) -> UInt64? {
        guard let en = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileSizeKey],
            options: [], errorHandler: nil) else { return nil }
        var total: UInt64 = 0
        for case let f as URL in en {
            let v = try? f.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
            total += UInt64(v?.totalFileAllocatedSize ?? v?.fileSize ?? 0)
        }
        return total
    }

    // MARK: Network (static domain scan)

    /// Common TLDs the scanner accepts. Deliberately finite: tokens like
    /// "main.js" or "index.d.ts" pattern-match a domain shape, and a TLD
    /// gate is what keeps them out of the report. Most 2-letter country
    /// codes are excluded on purpose — verified live that shader/colorspace
    /// identifier chains ("ycbcr.br", "…centerair.no") sail through them.
    private static let tldAllow: Set<String> = [
        "com", "net", "org", "io", "co", "dev", "app", "cloud", "ai", "me",
        "us", "uk", "de", "fr", "info", "biz", "tv", "gg", "sh", "so",
        "xyz", "site", "online", "tech", "gov", "edu"
    ]

    /// True-but-useless hosts every signed/linked Mac binary carries —
    /// certificate plumbing and RFC placeholders. Suppressed so the list
    /// stays about where THIS app points.
    private static let domainNoise: Set<String> = [
        "example.com", "example.org", "www.example.com",
        "crl.apple.com", "ocsp.apple.com", "www.apple.com", "ocsp2.apple.com",
        "certs.apple.com", "www.w3.org", "xml.org"
    ]

    static func network(_ t: AppCheckTarget, caps: AppCheckCapabilities) -> AppCheckNetworkInfo {
        let accessNote: String
        switch caps.sandboxed {
        case true:
            if caps.networkClient || caps.networkServer {
                accessNote = "Sandboxed — can use the network"
                    + (caps.networkServer ? " (and accept connections)" : "")
            } else {
                accessNote = "Sandboxed with no network entitlements — effectively offline"
            }
        case false:
            accessNote = "Not sandboxed — full network access"
        default:
            accessNote = t.kind == .app || t.kind == .executable
                ? "Unsigned — no sandbox, full network access"
                : "Not applicable"
        }

        var counts: [String: Int] = [:]
        var scanned: UInt64 = 0
        var truncated = false
        if let exec = t.executableURL {
            (counts, scanned, truncated) = scanDomains(exec, cap: 24 * 1024 * 1024)
        }
        let ranked = counts
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(40)
            .map { (domain: $0.key, hits: $0.value) }
        return AppCheckNetworkInfo(accessNote: accessNote, domains: Array(ranked), scannedBytes: scanned, truncated: truncated)
    }

    /// Printable-ASCII run scanner (native `strings` replacement) + domain
    /// shape check. Reads at most `cap` bytes so an Electron monster can't
    /// stall the report; the UI marks truncated scans.
    private static func scanDomains(_ url: URL, cap: Int) -> ([String: Int], UInt64, Bool) {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return ([:], 0, false) }
        defer { try? fh.close() }
        var counts: [String: Int] = [:]
        var total = 0
        var token: [UInt8] = []
        var truncated = false

        func flush() {
            defer { token.removeAll(keepingCapacity: true) }
            guard token.count >= 6, token.contains(0x2E) else { return }
            guard let s = String(bytes: token, encoding: .ascii) else { return }
            for candidate in extractDomains(from: s) {
                counts[candidate, default: 0] += 1
            }
        }

        while true {
            guard let chunk = try? fh.read(upToCount: 1 << 20), !chunk.isEmpty else { break }
            for byte in chunk {
                // Printable ASCII keeps a run alive; anything else ends it.
                if byte >= 0x21 && byte <= 0x7E {
                    token.append(byte)
                    if token.count > 2048 { token.removeAll(keepingCapacity: true) }   // binary noise, not a string
                } else {
                    flush()
                }
            }
            total += chunk.count
            if total >= cap { truncated = true; break }
        }
        flush()
        return (counts, UInt64(total), truncated)
    }

    /// Pull plausible hostnames out of one printable run: handles bare
    /// domains and URLs, validates label shape, gates on the TLD list.
    private static func extractDomains(from s: String) -> [String] {
        var out: [String] = []
        // Split on characters that can't be part of a hostname.
        for piece in s.lowercased().split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "/" || $0 == ":") }) {
            var host = String(piece)
            if let r = host.range(of: "://") { host = String(host[r.upperBound...]) }
            if let slash = host.firstIndex(of: "/") { host = String(host[..<slash]) }
            if let colon = host.firstIndex(of: ":") { host = String(host[..<colon]) }
            host = host.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            let labels = host.split(separator: ".", omittingEmptySubsequences: false)
            guard host.count <= 40, !domainNoise.contains(host),
                  labels.count >= 2, labels.count <= 4,
                  let tld = labels.last.map(String.init), tldAllow.contains(tld),
                  labels.allSatisfy({ l in
                      !l.isEmpty && l.count <= 63
                          && !l.hasPrefix("-") && !l.hasSuffix("-")
                          && l.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
                  }),
                  labels.dropLast().contains(where: { $0.contains(where: \.isLetter) })
            else { continue }
            out.append(host)
        }
        return out
    }

    // MARK: Disk images — look inside without opening anything

    /// Mount a dmg read-only and invisible (no Finder window, nothing runs,
    /// nothing auto-opens) and locate its payload: the first .app at the
    /// image root, else the first .pkg. Returns nil if the image can't be
    /// attached. License-bearing images get an automatic "Y" on stdin —
    /// we're reading, not installing; the user still sees the real license
    /// when they actually install.
    static func dmgAttach(_ url: URL) -> (mount: String, payload: URL?)? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        proc.arguments = ["attach", url.path, "-readonly", "-nobrowse", "-noautoopen", "-noverify", "-plist"]
        let outPipe = Pipe()
        let inPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = Pipe()
        proc.standardInput = inPipe
        do { try proc.run() } catch { return nil }
        inPipe.fileHandleForWriting.write(Data("Y\n".utf8))
        try? inPipe.fileHandleForWriting.close()

        let watchdog = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 60, execute: watchdog)
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        watchdog.cancel()
        guard proc.terminationStatus == 0,
              let xmlStart = data.range(of: Data("<?xml".utf8))?.lowerBound,
              let plist = (try? PropertyListSerialization.propertyList(from: data[xmlStart...], format: nil)) as? [String: Any],
              let entities = plist["system-entities"] as? [[String: Any]] else { return nil }

        guard let mount = entities.compactMap({ $0["mount-point"] as? String }).first else { return nil }

        let fm = FileManager.default
        let entries = (try? fm.contentsOfDirectory(atPath: mount)) ?? []
        func first(withExtension ext: String) -> URL? {
            entries.first { ($0 as NSString).pathExtension.lowercased() == ext && !$0.hasPrefix(".") }
                .map { URL(fileURLWithPath: mount).appendingPathComponent($0) }
        }
        let payload = first(withExtension: "app") ?? first(withExtension: "pkg")
        return (mount, payload)
    }

    /// Detach quietly; escalate to -force after a beat if something (an
    /// mds scan of the fresh mount, usually) still holds it.
    static func dmgDetach(_ mount: String) {
        if Shell.run("/usr/bin/hdiutil", ["detach", mount, "-quiet"], timeout: 20) != nil,
           !FileManager.default.fileExists(atPath: mount) { return }
        Thread.sleep(forTimeInterval: 2)
        _ = Shell.run("/usr/bin/hdiutil", ["detach", mount, "-force", "-quiet"], timeout: 20)
    }

    /// Container context for a dmg whose payload the report is really about.
    static func container(forDMG url: URL) -> AppCheckContainer {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? UInt64) ?? nil
        return AppCheckContainer(
            fileName: url.lastPathComponent,
            sizeBytes: size,
            imageSigner: ProcessTrust.evaluate(path: url.path).label.display,
            quarantine: quarantineInfo(url: url)
        )
    }

    // MARK: Fingerprint

    /// SHA-256 of the main executable (apps) or the file itself (dmg/pkg/
    /// binaries) — the hash VirusTotal indexes.
    static func sha256(_ t: AppCheckTarget) -> String? {
        (t.isBundle ? t.executableURL : t.url).flatMap(sha256(file:))
    }

    /// For payload-in-container reports the fingerprint worth looking up is
    /// the downloaded FILE (the dmg), not the app buried inside it.
    static func sha256(file url: URL) -> String? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        var hasher = SHA256()
        while let chunk = try? fh.read(upToCount: 4 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Running overlay

    /// Is this target running right now? Matches any process whose
    /// executable lives inside the bundle (apps) or IS the file (binaries).
    static func running(_ t: AppCheckTarget) -> AppCheckRunning? {
        guard let out = Shell.run("/bin/ps", ["-axo", "pid=,comm="]) else { return nil }
        let prefix = t.isBundle ? t.url.path + "/" : ""
        var match: Int?
        for line in out.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let space = trimmed.firstIndex(of: " "), let pid = Int(trimmed[..<space]) else { continue }
            let comm = trimmed[trimmed.index(after: space)...].trimmingCharacters(in: .whitespaces)
            if t.isBundle {
                // The main executable only — helpers show as their own apps.
                if comm.hasPrefix(prefix), comm.contains("/Contents/MacOS/") { match = pid; break }
            } else if comm == t.url.path {
                match = pid; break
            }
        }
        guard let pid = match else { return nil }
        let started = (Shell.run("/bin/ps", ["-p", "\(pid)", "-o", "lstart="]) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let conns = ProcessConnections.fetch(pid: pid).filter { !$0.isListening && $0.remote != nil }
        return AppCheckRunning(pid: pid, started: started, connections: Array(conns.prefix(12)))
    }

    // MARK: Verdict

    /// The Trust Engine combination rule, file-flavored. Red needs a strong
    /// signal (impersonation, hidden characters on unvouched code, a broken
    /// seal, a revoked/blocked verdict on top of an unvouched identity) or an
    /// unvouched identity PLUS corroboration; a lone unsigned dev tool is
    /// amber with honest copy.
    static func verdict(
        target t: AppCheckTarget,
        signing: AppCheckSigning,
        integrity: AppCheckIntegrity,
        gatekeeper: AppCheckGatekeeper,
        quarantine: AppCheckQuarantine?,
        caps: AppCheckCapabilities,
        inside: AppCheckInside,
        running: AppCheckRunning?
    ) -> AppCheckVerdict {
        let trust = signing.trust
        let elevated = trust.label.isElevated
        // A missing stapled ticket doesn't mean un-notarized — Gatekeeper
        // verifies notarization against Apple's records (verified live:
        // Ghostty staples nothing yet assesses "Notarized Developer ID").
        let notarized = trust.notarized
            || gatekeeper.saysNotarized
        var reasons: [AppCheckReason] = []
        var chips: [(String, AppCheckReason.Weight)] = []

        // -- signals ---------------------------------------------------------
        let name = t.displayName.replacingOccurrences(of: ".app", with: "")
        let impersonated = TrustEvaluator.impersonatedBrand(name: name, info: trust, path: t.checkPath)
        let postureFlags = ProcessPosture.quickFlags(path: t.checkPath, name: t.displayName)
        let hiddenChars = postureFlags.contains { $0.id == "uni" }
        let brokenSeal = integrity.intact == false
        let blocked = gatekeeper.accepted == false
        let freshDownload = quarantine.map { !$0.approved } ?? false
        let sensitiveAsks = caps.entries.filter(\.sensitive)
        let grabby = sensitiveAsks.count >= 2
        let strong = impersonated != nil || (hiddenChars && elevated) || brokenSeal
        // Gatekeeper rejection is NOT corroboration — it follows directly
        // from being unsigned, so counting it would paint every lone
        // homebrew-style tool red. The independent signals are a fresh
        // internet download and broad privacy asks.
        let combo = elevated && (grabby || freshDownload)

        // A named developer is not enough: until Apple has checked the app (or
        // when macOS won't say whether it has), nobody else vouches for it.
        var signedByDeveloper = false
        if case .developerID = trust.label { signedByDeveloper = true }
        let unchecked = signedByDeveloper && !notarized

        var tier: AppCheckTier = (strong || combo) ? .risky : (elevated || unchecked ? .caution : .trustworthy)
        // Containers are different: an unsigned disk image / installer file
        // is the industry norm even when the app inside is fully notarized —
        // the signature lives on the payload. When we can see inside (the
        // normal dmg path) the verdict comes from the payload target
        // instead; this fallback only fires when we can't, and honesty says
        // "can't tell", never "danger".
        let isContainer = t.kind == .dmg || t.kind == .pkg
        if isContainer, tier == .risky, impersonated == nil, !brokenSeal {
            tier = .caution
        }

        // -- reasons (Overview "Why" rows, mirroring the approved mockup) ----
        if let brand = impersonated {
            reasons.append(.init(weight: .bad, text: "Presents itself as \(brand), but isn't signed by them", tab: "Identity"))
        }
        if hiddenChars && elevated {
            reasons.append(.init(weight: .bad, text: "Invisible characters in its name — a disguise trick", tab: "Identity"))
        }
        switch trust.label {
        case .developerID(let who):
            reasons.append(.init(weight: .good, text: "Verified developer — \(who)", tab: "Identity"))
        case .apple:
            reasons.append(.init(weight: .good, text: "Made by Apple, part of macOS", tab: "Identity"))
        case .macAppStore:
            reasons.append(.init(weight: .good, text: "Distributed through the Mac App Store", tab: "Identity"))
        case .unsigned:
            reasons.append(.init(weight: elevated && tier == .risky ? .bad : .warn,
                                 text: "No developer identity — unsigned, so integrity can't be verified", tab: "Identity"))
        case .adhoc:
            reasons.append(.init(weight: .warn, text: "No developer identity (ad-hoc signature) — common for locally built tools", tab: "Identity"))
        case .unknown:
            reasons.append(.init(weight: .warn, text: "Signature couldn't be classified", tab: "Identity"))
        }
        if notarized {
            reasons.append(.init(weight: .good, text: "Notarized — Apple scanned it for malware", tab: "Identity"))
        }
        if unchecked {
            reasons.append(.init(weight: .warn, text: "Not notarized, so Apple hasn't checked it for malware", tab: "Identity"))
        }
        if brokenSeal {
            reasons.append(.init(weight: .bad, text: "Signature no longer matches the files on disk — it changed after signing", tab: "Identity"))
        } else if integrity.intact == true, trust.label.isElevated == false {
            reasons.append(.init(weight: .good, text: "Signature intact — matches every file on disk", tab: "Identity"))
        }
        if blocked {
            reasons.append(.init(weight: tier == .risky ? .bad : .warn,
                                 text: "Gatekeeper would block it; opening needs a manual override", tab: "Identity"))
        }
        if let q = quarantine, !q.approved {
            let from = q.sourceHost.map { " from \($0)" } ?? ""
            reasons.append(.init(weight: elevated ? .warn : .info,
                                 text: "Fresh download\(from) — macOS will run its first-open check", tab: "Identity"))
        }
        if grabby {
            let list = sensitiveAsks.prefix(3).map(\.name).joined(separator: ", ")
            reasons.append(.init(weight: elevated ? .warn : .info,
                                 text: "Can ask for \(list)\(sensitiveAsks.count > 3 ? " and more" : "")", tab: "Privacy"))
        } else if caps.entries.isEmpty && t.kind == .app && tier == .trustworthy {
            // Only reassuring when the verdict is already good — a fake that
            // declares nothing isn't a point in its favor.
            reasons.append(.init(weight: .good, text: "Declares no access to your camera, mic, or personal data", tab: "Privacy"))
        }
        if inside.loginItems > 0 || inside.privilegedHelpers > 0 {
            let what = inside.privilegedHelpers > 0 ? "a privileged helper" : "a login item"
            reasons.append(.init(weight: elevated ? .warn : .info, text: "Installs \(what)", tab: "Inside"))
        }
        if let r = running {
            let n = r.connections.count
            reasons.append(.init(weight: .info,
                                 text: "Running now" + (n > 0 ? " · \(n) active connection\(n == 1 ? "" : "s")" : ""),
                                 tab: "Network"))
        }

        // -- chips -----------------------------------------------------------
        if running != nil { chips.append(("Running now", .good)) }
        switch tier {
        case .risky:
            if trust.label == .unsigned { chips.append(("Unsigned", .bad)) }
            if impersonated != nil { chips.append(("Impersonation", .bad)) }
            if brokenSeal { chips.append(("Modified after signing", .bad)) }
            if !notarized { chips.append(("Not notarized", .bad)) }
            if grabby { chips.append(("Broad access", .warn)) }
        case .caution:
            if !unchecked { chips.append((trust.label == .adhoc ? "Ad-hoc signed" : "Unsigned", .warn)) }
            if !notarized { chips.append(("Not notarized", .warn)) }
        case .trustworthy:
            if notarized { chips.append(("Notarized", .good)) }
            if integrity.intact == true { chips.append(("Signature intact", .good)) }
            if freshDownload { chips.append(("Fresh download", .info)) }
        }
        if let tech = inside.techStack, tech != "Native (Swift / Objective-C)" {
            chips.append((tech, .info))
        }

        // -- sentence --------------------------------------------------------
        let sentence: String
        switch tier {
        case .trustworthy:
            var s = trust.label == .apple
                ? "Made by Apple and part of macOS."
                : "Signed by a verified developer" + (notarized ? " and notarized by Apple" : "")
                    + (integrity.intact == true ? " — and the signature still matches every file on disk." : ".")
            if freshDownload { s += " It's a fresh download, so macOS will run its usual first-open check." }
            sentence = s
        case .caution:
            if unchecked {
                sentence = "Signed by a verified developer, but Apple hasn't checked it. Only open it if you know where it came from."
            } else if isContainer {
                sentence = "The \(t.kind.rawValue.lowercased()) itself carries no signature — common even for legitimate downloads; the real signature lives on the app inside. Only continue if you trust where it came from."
            } else {
                sentence = "No developer identity behind this \(t.kind.rawValue.lowercased()) — normal for open-source and locally built tools, but nobody vouches for it. Only open it if you know where it came from."
            }
        case .risky:
            if let brand = impersonated {
                sentence = "This presents itself as \(brand) but isn't signed by them — a hallmark of a fake. Don't open it."
            } else if brokenSeal {
                sentence = "This was modified after it was signed — the seal is broken, so what's on disk isn't what the developer shipped."
            } else {
                var parts: [String] = ["Nobody signed this \(t.kind.rawValue.lowercased())"]
                if grabby { parts.append("it asks for \(sensitiveAsks.prefix(2).map { $0.name.lowercased() }.joined(separator: " and "))") }
                if blocked { parts.append("Gatekeeper would block it") }
                sentence = parts.joined(separator: ", and ") + ". Opening it means trusting an anonymous publisher."
            }
        }

        return AppCheckVerdict(tier: tier, sentence: sentence, reasons: reasons, chips: chips)
    }

    // MARK: Shell plumbing (codesign/spctl write to stderr — merge it)

    private static func runMerged(_ path: String, _ args: [String], timeout: TimeInterval = 10) -> String? {
        runMergedData(path, args, timeout: timeout).flatMap { String(data: $0, encoding: .utf8) }
    }

    private static func runMergedData(_ path: String, _ args: [String], timeout: TimeInterval = 10) -> Data? {
        guard FileManager.default.isExecutableFile(atPath: path) else { return nil }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = args
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        do { try proc.run() } catch { return nil }
        let watchdog = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        watchdog.cancel()
        return data
    }
}
