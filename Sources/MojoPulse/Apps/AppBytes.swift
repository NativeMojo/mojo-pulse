import Darwin
import Foundation

/// What the code of an app can do, as far as its files show. "Can" never means
/// that it does, or that macOS let it.
enum AppAbility: String, Codable, CaseIterable, Sendable {
    // The order is how much each one says, strongest first.
    case keyboard, screen, browser, serial, hardware, camera, microphone, counts, contacts, location, photos, calendar, control, report, guards, testMac, proof, bluetooth

    /// Names that are in a program only when it can do this.
    var marks: [String] {
        switch self {
        case .keyboard: ["CGEventTapCreate", "CGRequestListenEventAccess", "CGPreflightListenEventAccess"]
        case .screen: ["CGWindowListCreateImage", "SCStreamConfiguration", "SCScreenshotManager", "CGDisplayStreamCreate"]
        case .browser: ["Cookies.binarycookies", "Application Support/Google/Chrome"]
        case .serial: ["IOPlatformSerialNumber"]
        case .hardware: ["IOPlatformUUID", "gethostuuid"]
        case .counts: ["CGEventSourceCounterForEventType"]
        case .report: ["system_profiler"]
        case .guards: ["csrutil", "fdesetup"]
        case .testMac: ["kern.hv_vmm_present"]
        case .proof: ["DCAppAttestService", "DCDevice"]
        default: []
        }
    }
    /// What its Info.plist says before macOS lets it ask.
    var usage: [String] {
        switch self {
        case .camera: ["NSCameraUsageDescription"]
        case .microphone: ["NSMicrophoneUsageDescription"]
        case .bluetooth: ["NSBluetoothAlwaysUsageDescription", "NSBluetoothPeripheralUsageDescription"]
        case .contacts: ["NSContactsUsageDescription"]
        case .calendar: ["NSCalendarsUsageDescription", "NSCalendarsFullAccessUsageDescription"]
        case .photos: ["NSPhotoLibraryUsageDescription"]
        case .location: ["NSLocationUsageDescription", "NSLocationWhenInUseUsageDescription", "NSLocationAlwaysAndWhenInUseUsageDescription"]
        case .control: ["NSAppleEventsUsageDescription"]
        default: []
        }
    }
}

/// A file nobody can read without a key: it looks like pure noise from start to end.
struct HiddenFile: Codable, Hashable, Sendable {
    var name: String, size: UInt64
    /// Makers number their files anew in every version, so numbers do not make a file new.
    /// Runs of six or more of 0-9 and a-f, and other numbers, become "#".
    var plain: String {
        let b = Array(name.lowercased().utf8); var out: [UInt8] = [], i = 0; out.reserveCapacity(b.count)
        func digit(_ c: UInt8) -> Bool { c >= 48 && c <= 57 }
        while i < b.count {
            var j = i; while j < b.count, digit(b[j]) || b[j] >= 97 && b[j] <= 102 { j += 1 }
            if j - i < 6 { j = i; while j < b.count, digit(b[j]) { j += 1 } }
            if j > i { out.append(35); i = j } else { out.append(b[i]); i += 1 }
        }
        return String(decoding: out, as: UTF8.self)
    }
}

/// Looks into the files of an app without running anything in them.
enum AppBytes {
    /// Goes up when the marks or the rules below change. Then every app is read again, and nothing counts as new.
    static let rules = 1

    struct Found: Equatable, Sendable {
        /// In all of it, and in the part its own maker wrote: a browser engine brings many abilities along.
        var can: Set<AppAbility> = [], own: Set<AppAbility> = []
        var hidden: [HiddenFile] = []
        var files = 0
    }

    private static let engines = ["Electron Framework.framework", "Chromium Embedded Framework.framework", "QtWebEngineCore.framework", "nwjs Framework.framework"]
    private static let code: Set<String> = ["js", "mjs", "cjs", "jsc", "py", "sh", "rb", "pl", "lua", "asar"]
    private static let needles: [(AppAbility, [[UInt8]])] = AppAbility.allCases.compactMap { a in a.marks.isEmpty ? nil : (a, a.marks.map { Array($0.utf8) }) }

    /// Reads everything in one app. `stop` is asked before each file.
    static func look(_ root: URL, stop: () -> Bool = { false }) -> Found {
        var out = Found(), seen: Set<String> = []
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        guard let all = FileManager.default.enumerator(at: root.appendingPathComponent("Contents"), includingPropertiesForKeys: keys, options: []) else { return out }
        for case let url as URL in all {
            if stop() { return Found() }
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true, v.isSymbolicLink != true, let size = v.fileSize, size > 256 else { continue }
            autoreleasepool {
                guard let head = head(url) else { return }
                out.files += 1
                let engine = engines.contains { url.path.contains("/\($0)/") }, program = isProgram(head)
                if program || code.contains(url.pathExtension.lowercased()) {
                    guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return }
                    data.withUnsafeBytes { raw in
                        for part in program ? parts(raw) : [0..<raw.count] {
                            for (a, marks) in needles where !(engine ? out.can : out.own).contains(a) && marks.contains(where: { has(raw, part, $0) }) {
                                out.can.insert(a); if !engine { out.own.insert(a) }
                            }
                        }
                        if url.pathExtension.lowercased() == "asar" {
                            for (name, at, n) in archive(raw) where noise(name, UInt64(n), read: { from, len in Array(raw[(at + from)..<min(raw.count, at + from + len)]) }) {
                                if seen.insert(name).inserted { out.hidden.append(HiddenFile(name: (name as NSString).lastPathComponent, size: UInt64(n))) }
                            }
                        }
                    }
                } else if !isKnown(head), let f = try? FileHandle(forReadingFrom: url) {
                    defer { try? f.close() }
                    if noise(url.lastPathComponent, UInt64(size), read: { from, len in (try? f.seek(toOffset: UInt64(from))).flatMap { _ in try? f.read(upToCount: len) }.map(Array.init) ?? [] }) { out.hidden.append(HiddenFile(name: url.lastPathComponent, size: UInt64(size))) }
                }
            }
        }
        out.hidden.sort { ($0.size, $1.name) > ($1.size, $0.name) }
        return out
    }

    private static func head(_ url: URL) -> [UInt8]? {
        let f = open(url.path, O_RDONLY | O_NOFOLLOW); guard f >= 0 else { return nil }; defer { close(f) }
        var b = [UInt8](repeating: 0, count: 16); let n = pread(f, &b, 16, 0); return n == 16 ? b : nil
    }
    private static func has(_ raw: UnsafeRawBufferPointer, _ part: Range<Int>, _ mark: [UInt8]) -> Bool {
        guard let base = raw.baseAddress, part.lowerBound >= 0, part.upperBound <= raw.count, part.count >= mark.count else { return false }
        return memmem(base + part.lowerBound, part.count, mark, mark.count) != nil
    }

    // MARK: Programs

    static func isProgram(_ b: [UInt8]) -> Bool { [[0xcf, 0xfa, 0xed, 0xfe], [0xca, 0xfe, 0xba, 0xbe], [0xca, 0xfe, 0xba, 0xbf]].contains(Array(b.prefix(4))) && !(b[0] == 0xca && b[3] == 0xbe && b[7] > 30) }

    /// Where names and words are in a program, for one kind of processor. Instructions are left out.
    /// What a file says about itself may be wrong on purpose: no size in it counts for more than the file has.
    static func parts(_ raw: UnsafeRawBufferPointer) -> [Range<Int>] {
        func u32(_ o: Int, big: Bool = false) -> Int { guard o >= 0, o + 4 <= raw.count else { return 0 }; let v = raw.loadUnaligned(fromByteOffset: o, as: UInt32.self); return Int(big ? v.bigEndian : v.littleEndian) }
        func u64(_ o: Int, big: Bool = false) -> Int { guard o >= 0, o + 8 <= raw.count else { return 0 }; let v = raw.loadUnaligned(fromByteOffset: o, as: UInt64.self); return Int(min(big ? v.bigEndian : v.littleEndian, UInt64(raw.count))) }
        func name(_ o: Int) -> String { guard o >= 0, o + 16 <= raw.count else { return "" }; return String(decoding: raw[o..<(o + 16)].prefix { $0 != 0 }, as: UTF8.self) }
        var base = 0
        if [0xcafebabe, 0xcafebabf].contains(u32(0, big: true)) {
            let wide = u32(0, big: true) == 0xcafebabf, n = min(u32(4, big: true), 30), step = wide ? 32 : 20
            let all = (0..<n).map { i in let o = 8 + i * step; return (kind: u32(o, big: true), at: wide ? u64(o + 8, big: true) : u32(o + 8, big: true)) }
            guard let one = all.first(where: { $0.kind == 0x0100_000c }) ?? all.first else { return [] }
            base = one.at
        }
        guard u32(base) == 0xfeedfacf else { return [] }
        var out: [Range<Int>] = [], o = base + 32
        func add(_ at: Int, _ n: Int) { let a = base + at; if at > 0, n > 0, a < raw.count { out.append(a..<min(raw.count, a + n)) } }
        for _ in 0..<min(u32(base + 16), 4000) {
            let command = u32(o), size = u32(o + 4); guard size >= 8, o + size <= raw.count else { break }
            if command == 0x19 {
                let segment = name(o + 8)
                if segment == "__LINKEDIT" { add(u64(o + 40), u64(o + 48)) }
                for i in 0..<min(u32(o + 64), 400) {
                    let s = o + 72 + i * 80; guard s + 80 <= o + size else { break }
                    if ["__text", "__stubs", "__stub_helper", "__objc_stubs", "__unwind_info", "__eh_frame", "__gcc_except_tab"].contains(name(s)) || [1, 12, 18].contains(u32(s + 64) & 0xff) { continue }
                    add(u32(s + 48), u64(s + 40))
                }
            }
            o += size
        }
        return out
    }

    // MARK: Archives

    /// The files inside an Electron archive: name, where it starts, how long it is.
    static func archive(_ raw: UnsafeRawBufferPointer) -> [(String, Int, Int)] {
        func u32(_ o: Int) -> Int { o + 4 <= raw.count ? Int(raw.loadUnaligned(fromByteOffset: o, as: UInt32.self).littleEndian) : 0 }
        let start = 8 + u32(4), n = u32(12)
        guard n > 1, n < 60_000_000, 16 + n <= raw.count, let top = try? JSONSerialization.jsonObject(with: Data(raw[16..<(16 + n)])) as? [String: Any] else { return [] }
        var out: [(String, Int, Int)] = []
        func walk(_ d: [String: Any], _ folder: String, _ deep: Int) {
            guard deep < 60, let files = d["files"] as? [String: Any] else { return }
            for (k, v) in files {
                guard let v = v as? [String: Any] else { continue }
                if v["files"] != nil { walk(v, folder + k + "/", deep + 1) } else if let at = (v["offset"] as? String).flatMap(Int.init), let size = v["size"] as? Int, at >= 0, size >= 0, at <= raw.count - start, size <= raw.count - start - at { out.append((folder + k, start + at, size)) }
            }
        }
        walk(top, "", 0); return out
    }

    // MARK: Noise

    private static let first: [[UInt8]] = ["\u{89}PNG", "PK\u{03}\u{04}", "wOF2", "wOFF", "BZh", "RIFF", "OggS", "ID3", "GIF8", "BOMStore", "icns", "%PDF", "\u{7f}ELF", "fLaC", "\0asm", "bvx", "GGUF", "xar!", "MTLB", "caff", "Rar!", "pbz", "LZIP", "AA01", "SQLite", "bplist"].map { Array($0.unicodeScalars.map { UInt8($0.value & 0xff) }) }
        + [[0xff, 0xd8], [0x1f, 0x8b], [0x28, 0xb5, 0x2f, 0xfd], [0xfd, 0x37, 0x7a, 0x58, 0x5a], [0x04, 0x22, 0x4d, 0x18], [0x00, 0x00, 0x01, 0x00], [0x1a, 0x45, 0xdf, 0xa3], [0x37, 0x7a, 0xbc, 0xaf], [0x00, 0x00, 0x00, 0x0c, 0x4a, 0x58, 0x4c], [0xff, 0x0a], [0xff, 0xfb], [0xff, 0xf3], [0xff, 0xf1], [0x4d, 0x5a, 0x90]]
    /// Packed files that do not say so in their first bytes.
    private static let packed: Set<String> = ["br", "jpg", "jpeg", "png", "webp", "mp4", "mov", "m4a", "mp3", "aac", "woff2", "car", "icns", "heic", "avif", "onnx", "tflite", "metallib", "caf", "jxl", "sig", "aar", "mlmodel", "astc", "ktx", "ktx2", "pvr", "basis", "opus", "cat", "lzfse", "lz4"]

    /// It says what it is: a picture, a film, an archive.
    static func isKnown(_ b: [UInt8]) -> Bool { first.contains { b.starts(with: $0) } || b.count >= 8 && (Array(b[4..<8]) == Array("ftyp".utf8) || Array(b[4..<8]) == Array("TFL3".utf8)) || isProgram(b) }

    static func noise(_ name: String, _ size: UInt64, read: (Int, Int) -> [UInt8]) -> Bool {
        guard size >= 16384, !packed.contains((name as NSString).pathExtension.lowercased()) else { return false }
        let n = min(Int(size), 65536), last = Int(size) - n
        for k in last == 0 ? [0] : [0, 0.33, 0.66, 1] {
            let b = read(Int(Double(last) * k), n)
            if k == 0, b.count >= 16, isKnown(Array(b.prefix(16))) { return false }
            if b.count < 16384 || uneven(b) > 400 { return false }
        }
        return true
    }
    /// How far the bytes are from being spread evenly (chi-square). Encrypted data is near 255 at
    /// any length. Sound can look like it, but in 64 KB it is above 600.
    static func uneven(_ b: [UInt8]) -> Double {
        var n = [Int](repeating: 0, count: 256); b.withUnsafeBufferPointer { p in for v in p { n[Int(v)] += 1 } }
        let each = Double(b.count) / 256; return n.reduce(0) { $0 + (Double($1) - each) * (Double($1) - each) / each }
    }
}
