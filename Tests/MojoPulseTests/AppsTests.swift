import AppKit
import Foundation
import Testing
@testable import MojoPulse

private let day = 86400.0, now = Calendar.current.date(bySettingHour: 14, minute: 30, second: 0, of: Date())!
private func maker(_ n: String, _ team: String? = nil) -> AppMaker { AppMaker(kind: .developer, name: n, team: team ?? "T-\(n)") }
private func v(_ n: String, _ ago: Double, _ m: AppMaker = maker("Acme Software, Inc."), _ own: [AppAbility] = [], _ files: [String] = [], can: [AppAbility]? = nil, read: Bool = true) -> AppVersion {
    AppVersion(version: n, build: n, at: now.addingTimeInterval(-ago * day), maker: m, can: can ?? own, own: own, hidden: files.map { HiddenFile(name: $0, size: 5000) }, read: read)
}
private func found(_ name: String, _ n: String, stamp: String? = nil, path: String? = nil, bundle: String? = nil, ago: Double = 0) -> AppFound {
    AppFound(path: path ?? "/Applications/\(name).app", name: name, bundle: bundle ?? "com.\(name)", version: n, build: n, at: now.addingTimeInterval(-ago * day), stamp: stamp ?? n)
}
private func record(_ versions: [AppVersion], since: Double? = nil, name: String = "Tool") -> AppRecord { AppRecord(id: "com.\(name)", name: name, path: "/Applications/\(name).app", bundle: "com.\(name)", since: since.map { now.addingTimeInterval(-$0 * day) }, versions: versions, stamp: "x") }
private func memory(_ r: AppRecord...) -> AppMemory { var m = AppMemory(); m.since = now.addingTimeInterval(-90 * day); r.forEach { m.apps[$0.id] = $0 }; return m }

@Suite("Who made an app") struct AppMakerTests {
    @Test(arguments: ["Dana Miller", "Mary-Jane O\u{2019}Brien", "Ian McDonald", "Ludwig van Beethoven", "Jose M. Garcia", "\u{674e}\u{5c0f}\u{9f99}", "Kim de Vries"]) func person(_ n: String) { #expect(MakerKind.isPerson(n)) }
    @Test(arguments: ["Nimbus Labs, Inc.", "Google LLC", "OpenAI OpCo, LLC", "Anthropic PBC", "The Document Foundation", "Spotify", "JetBrains s.r.o.", "RASPBERRY PI LTD", "Bohemian Coding", "Shenzhen Creality 3D Technology Co., Ltd", "Panic, Inc.", "Zoom Video Communications, Inc.", "1Password", "Brightside Software", "Slack Technologies", ""]) func company(_ n: String) { #expect(!MakerKind.isPerson(n)) }

    /// Cursor and Grok Build carry one person's name, but a company makes them.
    @Test func aCompanyThatSignsLikeAPerson() {
        let c = AppMaker(TrustInfo(label: .developerID("Robin Example (VDXQ22DGB9)"), teamID: "VDXQ22DGB9", hardenedRuntime: true, notarized: true), bundle: nil); #expect(c.name == "Anysphere" && !c.isPerson)
        #expect(AppMaker(TrustInfo(label: .developerID("Robin Example (AB12CD34EF)"), teamID: "AB12CD34EF", hardenedRuntime: true, notarized: true), bundle: nil).isPerson)
    }

    @Test func anotherMaker() {
        let a = maker("Acme, Inc.", "A1")
        #expect(maker("Dana Miller", "B2").isAnother(than: a))
        #expect(!maker("Acme Europe Ltd", "A1").isAnother(than: a), "the same account under a new name")
        #expect(!maker("Acme LLC", "C3").isAnother(than: a), "the same name on a new account")
        #expect(AppMaker(kind: .nobody).isAnother(than: a)); #expect(!a.isAnother(than: AppMaker(kind: .nobody)), "getting a signature is good")
        #expect(!AppMaker(kind: .unknown).isAnother(than: a)); #expect(!a.isAnother(than: AppMaker(kind: .unknown)))
        #expect(!AppMaker(kind: .store, team: "A1").isAnother(than: a), "the same maker, now in the App Store")
    }
}

@Suite("What an update changed") struct AppChangeTests {
    @Test func oneThingIsNormal() {
        let one = memory(record([v("1", 40), v("2", 1, .init(kind: .developer, name: "Acme Software, Inc.", team: "T-Acme Software, Inc."), [.bluetooth])]))
        guard case .one(let c) = one.state(one.here[0], now: now) else { Issue.record("\(one.state(one.here[0], now: now))"); return }
        #expect(c.can == [.bluetooth] && !c.isHidden)
        let file = memory(record([v("1", 40), v("2", 1, maker("Acme Software, Inc."), [], ["core.bin"])])); #expect(!file.state(file.here[0], now: now).isOpen)
        let old = memory(record([v("1", 40), v("2", 20, maker("Acme Software, Inc."), [.bluetooth])])); #expect(old.state(old.here[0], now: now) == .plain, "after two weeks it is only history")
    }

    @Test func aFileAndAnAbility() {
        let m = memory(record([v("1", 40), v("2", 1, maker("Acme Software, Inc."), [.serial], ["core.bin"])])), r = m.here[0]
        guard case .hidden(let c) = m.state(r, now: now) else { Issue.record("not hidden"); return }
        var said = m; said.answer(r.id, c.answer, true); #expect(said.state(said.here[0], now: now) == .fine(c))
        said.answer(r.id, c.answer, false); #expect(said.state(said.here[0], now: now).isOpen)
        #expect(m.state(r, now: now.addingTimeInterval(31 * day)) == .plain)
    }

    @Test func whatIsNotNew() {
        #expect(AppChange(v("1", 2, maker("A"), [], ["a1b2c3d4-pack.bin", "part-7.dat"]), v("2", 1, maker("A"), [], ["ffee00aa-pack.bin", "part-8.dat"])).files.isEmpty, "files with new numbers in their names")
        #expect(AppChange(v("1", 2, maker("A"), []), v("2", 1, maker("A"), [], can: [.serial, .keyboard])).can.isEmpty, "the browser engine brought it")
        #expect(AppChange(v("1", 2, maker("A"), [], read: false), v("2", 1, maker("A"), [.serial], ["x.bin"])).isNothing, "the version before could not be read")
    }

    @Test func anotherMakerWins() {
        let m = memory(record([v("3.1", 40), v("3.2", 1, maker("Dana Miller"), [.serial], ["core.bin"])]))
        guard case .maker(let c) = m.state(m.here[0], now: now) else { Issue.record("no maker"); return }
        #expect(c.answer == "maker|T-Dana Miller")
        // The answer holds for later versions by the same person too.
        var n = m; n.answer("com.Tool", c.answer, true); n.apps["com.Tool"]!.versions.append(v("3.3", 0, maker("Dana Miller"), [.serial], ["core.bin"])); #expect(!n.state(n.here[0], now: now).isOpen)
        // One nobody answered is not hidden by the next update.
        var later = m; later.apps["com.Tool"]!.versions.append(v("3.3", 0, maker("Dana Miller"), [.serial], ["core.bin"])); #expect(later.state(later.here[0], now: now).isOpen)
    }

    /// The user did what Pulse said and installed the real one again.
    @Test func theMakerIsBack() {
        let acme = maker("Acme Software, Inc."), none = AppMaker(kind: .nobody), lee = maker("Jo Lee"), unread = AppMaker(kind: .unknown)
        func state(_ m: AppMaker...) -> AppMemory.State { let n = memory(record(m.enumerated().map { v("1.\($0)", Double(m.count - $0), $1) })); return n.state(n.here[0], now: now) }
        #expect(state(acme, none).isOpen); #expect(!state(acme, none, acme).isOpen); #expect(!state(acme, lee, acme).isOpen); #expect(state(acme, lee, lee).isOpen)
        #expect(state(acme, unread, lee).isOpen, "a signature Pulse could not read hides nothing"); #expect(state(acme, unread, none).isOpen); #expect(!state(acme, unread, acme).isOpen); #expect(!state(acme, unread).isOpen)
        guard case .maker(let c) = state(acme, none, lee) else { Issue.record("no maker"); return }; #expect(c.from.maker == acme && c.to.maker == lee)
        #expect(!state(none, lee).isOpen)
        let news = AppNews(memory(record([v("1", 3, acme), v("1", 2, none), v("2", 1, acme)])), now: now); #expect(!news.warm && news.text.contains("same makers"))
    }

    @Test func aNewAppByAPerson() {
        let dana = maker("Dana Miller")
        func state(_ r: AppRecord, _ more: AppRecord...) -> AppMemory.State { var m = memory(r); more.forEach { m.apps[$0.id] = $0 }; return m.state(r, now: now) }
        #expect(state(record([v("1", 0, dana, [.keyboard])], since: 0)) == .person)
        #expect(state(record([v("1", 0, dana, [.keyboard])])) == .plain, "it was here before Pulse")
        #expect(state(record([v("1", 0, dana, [.camera])], since: 0)) == .plain, "it cannot watch much")
        #expect(state(record([v("1", 0, dana, [], can: [.keyboard])], since: 0)) == .plain, "only its browser engine can")
        #expect(state(record([v("1", 0, maker("Acme, Inc."), [.keyboard])], since: 0)) == .plain)
        #expect(state(record([v("1", 0, dana, [.screen])], since: 0), record([v("1", 50, dana)], name: "Other")) == .plain, "the user already has an app of theirs")
        #expect(state(record([v("1", 40, dana, [.keyboard])], since: 40)) == .plain)
    }

    @Test func others() {
        let none = memory(record([v("1", 40, AppMaker(kind: .nobody))])); #expect(none.state(none.here[0], now: now) == .nobody && !none.state(none.here[0], now: now).isOpen)
        let shut = memory(record([v("1", 40, read: false)])); #expect(shut.state(shut.here[0], now: now) == .closed)
        var f = v("1", 1, AppMaker(kind: .nobody)); f.fake = "ChatGPT"; let fake = memory(record([f])); #expect(fake.state(fake.here[0], now: now) == .fake("ChatGPT"))
    }
}

@Suite("What Pulse remembers about apps") struct AppMemoryTests {
    @Test func firstReadingIsNotNews() {
        var m = AppMemory(); m.take(found("Tool", "1", ago: 3), v("1", 3, maker("Dana Miller"), [.keyboard]), now: now, first: true)
        #expect(m.here[0].since == nil && m.state(m.here[0], now: now) == .plain); #expect(!m.isDue(found("Tool", "1"))); #expect(m.isDue(found("Tool", "2")))
        m.take(found("New", "1"), v("1", 0, maker("Jo Lee"), [.keyboard]), now: now, first: false); #expect(m.state(m.apps["com.New"]!, now: now) == .person)
    }
    @Test func versions() {
        var m = AppMemory(); for k in 1...9 { m.take(found("Tool", "\(k)"), v("\(k)", Double(20 - k)), now: now, first: k == 1) }
        #expect(m.here[0].versions.map(\.version) == ["4", "5", "6", "7", "8", "9"])
        m.take(found("Tool", "9", stamp: "again"), v("9", 0), now: now, first: false); #expect(m.here[0].versions.count == 6 && m.here[0].stamp == "again" && m.here[0].now.at == v("9", 11).at, "only touched, not updated")
        m.take(found("Tool", "9", stamp: "swap"), v("9", 0, maker("Dana Miller")), now: now, first: false); #expect(m.state(m.here[0], now: now).isOpen, "the same version from someone else")
        m.take(found("Tool", "10"), v("10", 5), now: now, first: false); #expect(zip(m.here[0].versions, m.here[0].versions.dropFirst()).allSatisfy { $0.at <= $1.at })
    }
    @Test func movedCopiedAndGone() {
        var m = AppMemory(); m.take(found("Tool", "1"), v("1", 30), now: now, first: true)
        // A second copy elsewhere is an app of its own.
        m.take(found("Tool", "1", path: "/Applications/Old/Tool.app"), v("1", 1), now: now, first: false); #expect(m.apps.count == 2)
        m.miss(["/Applications/Tool.app"], now: now); #expect(m.here.count == 1)
        // The first one moves: still the same app, with its past.
        m.miss([], now: now); m.take(found("Tool", "2", path: "/Applications/Tools/Tool.app"), v("2", 0), now: now, first: false); #expect(m.here.count == 1 && m.apps.count == 2)
        m.miss(["/Applications/Tools/Tool.app"], now: now.addingTimeInterval(61 * day)); #expect(m.apps.count == 1 && m.here.count == 1)
    }
    /// Moved, renamed or put back, with the same files.
    @Test func movedWithoutAnUpdate() {
        var m = AppMemory(); m.take(found("Tool", "1"), v("1", 30, maker("Dana Miller"), [.keyboard]), now: now, first: true); m.answer("com.Tool", "person", true)
        let there = found("Tool", "1", path: "/Applications/Tools/Tool.app"); m.miss([there.path], now: now); #expect(m.here.isEmpty && m.isDue(there))
        m.take(there, v("1", 0, maker("Dana Miller"), [.keyboard]), now: now, first: false); #expect(m.here.map(\.path) == [there.path] && !m.isDue(there) && m.here[0].versions.count == 1 && m.here[0].fine == ["person"])
        m.miss([], now: now); #expect(m.isDue(there)); m.take(there, v("1", 0, maker("Dana Miller"), [.keyboard]), now: now, first: false); #expect(m.here.count == 1 && m.state(m.here[0], now: now) == .plain)
    }
    /// Signed anew in place: its files still say they are months old.
    @Test func changedInPlace() {
        var m = AppMemory(); m.take(found("Tool", "1", ago: 90), v("1", 90), now: now, first: true)
        m.take(found("Tool", "1", stamp: "patched", ago: 90), v("1", 90, AppMaker(kind: .nobody)), now: now, first: false); #expect(m.here[0].now.at == now); #expect(m.state(m.here[0], now: now).isOpen)
    }
    @Test func newRulesAreNotNews() {
        var m = AppMemory(); m.take(found("Tool", "1"), v("1", 30, maker("A"), []), now: now, first: true); m.rules = 0; #expect(m.isDue(found("Tool", "1")))
        m.take(found("Tool", "1"), v("1", 30, maker("A"), [.serial], ["x.bin"]), now: now, first: false, sameRules: false); #expect(m.state(m.here[0], now: now) == .plain && m.here[0].now.own == [.serial] && m.here[0].versions.count == 1)
        m.take(found("Tool", "2"), v("2", 0, maker("A"), [.serial, .proof], ["x.bin", "y.bin"]), now: now, first: false, sameRules: false); #expect(m.here[0].versions.count == 2 && !m.state(m.here[0], now: now).isOpen)
    }
    @Test func file() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: dir) }
        let f = AppFile(url: dir.appendingPathComponent("apps.json")), m = memory(record([v("1", 40), v("2", 1, maker("Dana Miller"), [.serial], ["core.bin"])], since: 40)); f.write(m)
        #expect(f.read() == m); #expect(try FileManager.default.attributesOfItem(atPath: f.url.path)[.posixPermissions] as? Int == 0o600)
        try Data("broken".utf8).write(to: f.url); #expect(f.read() == AppMemory())
    }
}

@Suite("Looking into an app") struct AppBytesTests {
    static func noise(_ n: Int) -> Data { var g = SystemRandomNumberGenerator(); return Data((0..<n).map { _ in UInt8.random(in: 0...255, using: &g) }) }
    /// An app made here, with the program given.
    static func app(_ files: [String: Data], _ info: [String: Any] = [:]) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)/Sample.app"), f = FileManager.default
        for (name, data) in files { let u = dir.appendingPathComponent("Contents/\(name)"); try f.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try data.write(to: u) }
        try f.createDirectory(at: dir.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        let all: [String: Any] = ["CFBundleIdentifier": "com.sample", "CFBundleShortVersionString": "1.2", "CFBundleVersion": "12", "CFBundleExecutable": "Sample"].merging(info) { $1 }
        try PropertyListSerialization.data(fromPropertyList: all, format: .xml, options: 0).write(to: dir.appendingPathComponent("Contents/Info.plist")); return dir
    }
    /// A tiny program for this kind of Mac with one section of words and one of instructions.
    static func program(words: String, code: String) -> Data {
        var d = Data(); func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }; func u64(_ v: Int) { withUnsafeBytes(of: UInt64(v).littleEndian) { d.append(contentsOf: $0) } }
        func name(_ s: String) { d.append(contentsOf: Array(s.utf8) + [UInt8](repeating: 0, count: 16 - s.utf8.count)) }
        let size = 72 + 160, at = 32 + size; u32(0xfeedfacf); u32(0x0100000c); u32(0); u32(2); u32(1); u32(size); u32(0); u32(0)
        u32(0x19); u32(size); name("__TEXT"); u64(0); u64(0); u64(0); u64(0); u32(0); u32(0); u32(2); u32(0)
        for (n, from, len) in [("__cstring", at, 256), ("__text", at + 256, 256)] { name(n); name("__TEXT"); u64(0); u64(len); u32(from); u32(0); u32(0); u32(0); u32(0); u32(0); u32(0); u32(0) }
        for s in [words, code] { d.append(contentsOf: Array(s.utf8) + [UInt8](repeating: 0, count: 256 - s.utf8.count)) }
        return d
    }

    @Test func abilitiesAndFiles() throws {
        let app = try Self.app(["MacOS/Sample": Self.program(words: "IOPlatformSerialNumber", code: "CGEventTapCreate"), "Resources/core.bin": Self.noise(60_000), "Resources/words.txt": Data(String(repeating: "hello world, this is text. ", count: 3000).utf8),
                                "Resources/photo.png": Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]) + Self.noise(60_000), "Resources/app.js": Data("const x = 'kern.hv_vmm_present'; \(String(repeating: "a", count: 300))".utf8),
                                "Frameworks/Electron Framework.framework/Electron Framework": Self.program(words: "CGWindowListCreateImage", code: "")], ["NSCameraUsageDescription": "x"])
        defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
        let x = AppBytes.look(app)
        #expect(x.own == [.serial, .testMac], "words count, instructions do not"); #expect(x.can == [.serial, .testMac, .screen]); #expect(x.hidden.map(\.name) == ["core.bin"])
        let f = try #require(AppReader.one(app)), v = AppReader.look(f)
        #expect(f.name == "Sample" && f.version == "1.2" && f.build == "12" && f.bundle == "com.sample"); #expect(v.maker.kind == .nobody && v.read && v.own.contains(.camera) && v.can.contains(.screen) && !v.own.contains(.screen))
        #expect(AppReader.one(app)?.stamp == f.stamp); try Self.noise(400).write(to: app.appendingPathComponent("Contents/MacOS/Sample")); #expect(AppReader.one(app)?.stamp != f.stamp)
    }
    /// Sound is nearly as even as encrypted data.
    @Test func soundIsNotScrambled() throws {
        var sound = Self.noise(200_000); for i in stride(from: 0, to: sound.count, by: 20) { sound[i] = sound[i] & 0x3f }
        let app = try Self.app(["Resources/ring.pcm": sound, "Resources/small.bin": Self.noise(17_000), "Resources/tiny.bin": Self.noise(9000)]); defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
        #expect(AppBytes.look(app).hidden.map(\.name) == ["small.bin"])
    }
    /// Files that only look like programs or archives must not stop Pulse.
    @Test func brokenFiles() throws {
        var bad: [String: Data] = [:]; let whole = Self.program(words: "x", code: "y")
        for n in [17, 40, 60, 100, 200, 300] { bad["MacOS/cut\(n)"] = whole.prefix(n) + Data(repeating: 0xff, count: 300) }
        for k in 0..<12 { bad["Resources/a\(k).asar"] = Self.noise(700 + k); bad["MacOS/fat\(k)"] = Data([0xca, 0xfe, 0xba, 0xbe, 0, 0, 0, UInt8(k)]) + Self.noise(900); bad["MacOS/thin\(k)"] = Data([0xcf, 0xfa, 0xed, 0xfe]) + Self.noise(900) }
        bad["Resources/huge.asar"] = Data([4, 0, 0, 0, 0xff, 0xff, 0xff, 0x7f, 0xff, 0xff, 0xff, 0x7f, 0xff, 0xff, 0xff, 0x7f]) + Self.noise(600)
        // Sizes and places as big as a number can be, in a program for one kind of Mac, in one for two, and in an archive.
        let most = Data(repeating: 0xff, count: 8); for (k, o) in [72, 80, 88, 32 + 72 + 40, 32 + 72 + 80 + 40].enumerated() { var d = whole; d.replaceSubrange(o..<(o + 8), with: most); bad["MacOS/big\(k)"] = d }
        var link = whole; link.replaceSubrange(40..<56, with: Array("__LINKEDIT".utf8) + [UInt8](repeating: 0, count: 6)); link.replaceSubrange(72..<88, with: most + most); bad["MacOS/link"] = link
        bad["MacOS/wide"] = Data([0xca, 0xfe, 0xba, 0xbf, 0, 0, 0, 1, 1, 0, 0, 0x0c, 0, 0, 0, 0]) + most + most + Self.noise(600)
        for (k, at) in ["9223372036854775807", "9223372036854775000", "-5"].enumerated() {
            let list = Data("{\"files\":{\"a.bin\":{\"offset\":\"\(at)\",\"size\":9223372036854775807},\"b.bin\":{\"offset\":\"\(at)\",\"size\":20000}}}".utf8); func u(_ n: Int) -> Data { withUnsafeBytes(of: UInt32(n).littleEndian) { Data($0) } }
            bad["Resources/far\(k).asar"] = u(4) + u(list.count + 8) + u(list.count + 4) + u(list.count) + list + Self.noise(400)
        }
        let app = try Self.app(bad); defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
        #expect(AppBytes.look(app).files == bad.count + 1)
    }
}

@Suite("Names without their numbers") struct HiddenFileTests {
    @Test(arguments: ["core.bin": "core.bin", "part-07.dat": "part-#.dat", "a1b2c3d4-Pack.bin": "#-pack.bin", "abc12.bin": "abc#.bin", "v1.2.3": "v#.#.#", "deadbeef": "#", "facade9x": "#x", "12ab": "#ab", "x12ab34z": "x#z", "": "", "\u{fc}ber9": "\u{fc}ber#"]) func plain(_ name: String, _ want: String) {
        #expect(HiddenFile(name: name, size: 1).plain == want); #expect(name.lowercased().replacing(/[0-9a-f]{6,}|[0-9]+/, with: "#") == want)
    }
}

@MainActor @Suite("Watching the apps") struct AppWatchTests {
    /// A Mac with apps that change when the test says so.
    private final class Mac: @unchecked Sendable {
        var apps: [AppFound]? = [], versions: [String: AppVersion] = [:], reads: [String] = []; let lock = NSLock()
        var reader: AppReader { AppReader(list: { self.lock.withLock { self.apps } }, read: { f in self.lock.withLock { self.reads.append(f.name); return self.versions["\(f.name) \(f.version)"] ?? v(f.version, 0) } }) }
    }

    @Test func firstReadingThenUpdates() async {
        let mac = Mac(); mac.apps = [found("One", "1"), found("Two", "1")]; let w = AppWatch(file: nil, reader: mac.reader); var ticks = 0; w.onChange = { ticks += 1 }
        await w.look(now: now); #expect(w.memory.since == now && w.memory.here.count == 2 && w.progress == nil && w.findings(now: now).isEmpty && ticks == 1)
        await w.look(now: now); #expect(mac.reads == ["One", "Two"], "nothing changed, nothing is read")
        // An update is read once its files stand still.
        mac.versions["One 2"] = v("2", 0, maker("Acme Software, Inc."), [.serial], ["core.bin"]); mac.apps = [found("One", "2", stamp: "half"), found("Two", "1")]
        await w.look(now: now); #expect(mac.reads.count == 2); mac.apps = [found("One", "2"), found("Two", "1")]; await w.look(now: now); #expect(mac.reads.count == 2)
        await w.look(now: now); #expect(mac.reads.count == 3); let f = w.findings(now: now); #expect(f.map(\.kind) == [.hidden] && ticks == 2)
        #expect(w.findings(now: now.addingTimeInterval(8 * day)).isEmpty, "an alert does not stay for ever"); #expect(w.memory.state(w.memory.apps["com.One"]!, now: now.addingTimeInterval(8 * day)).isOpen, "the page does")
        // The answer on the alert reaches the page, and can be taken back.
        w.allowed(f[0].signature, true); #expect(w.findings(now: now).isEmpty); w.allowed(f[0].signature, false); #expect(w.findings(now: now).count == 1)
        w.allowed("around:stranger:x", true); w.allowed("apps:hidden:nobody|1", true); #expect(w.findings(now: now).count == 1)
    }
    @Test func aRunningAppIsReadAtOnce() async {
        let mac = Mac(); mac.apps = [found("One", "1")]; let w = AppWatch(file: nil, reader: mac.reader); await w.look(now: now)
        mac.versions["Buddy 1"] = v("1", 0, maker("Jonas Berg"), [.keyboard]); mac.apps!.append(found("Buddy", "1")); await w.look(opened: "/Applications/Buddy.app", now: now)
        let f = w.findings(now: now); #expect(f.map(\.kind) == [.person]); w.allowed(f[0].signature, true); #expect(w.findings(now: now).isEmpty)
    }
    /// Real files, from the first reading to the alert.
    @Test func anUpdateOnDisk() async throws {
        let app = try AppBytesTests.app(["MacOS/Sample": AppBytesTests.program(words: "hello", code: "")]); defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
        let w = AppWatch(file: nil, reader: AppReader(list: { AppReader.one(app).map { [$0] } ?? [] }, read: AppReader.look)); await w.look(); #expect(w.memory.here.map(\.now.version) == ["1.2"] && w.findings().isEmpty)
        try AppBytesTests.program(words: "IOPlatformSerialNumber", code: "").write(to: app.appendingPathComponent("Contents/MacOS/Sample")); try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/Resources"), withIntermediateDirectories: true)
        try AppBytesTests.noise(248_000).write(to: app.appendingPathComponent("Contents/Resources/core.bin"))
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.sample", "CFBundleShortVersionString": "1.3", "CFBundleVersion": "13", "CFBundleExecutable": "Sample"], format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
        await w.look(); await w.look(); let f = try #require(w.findings().first); #expect(f.kind == .hidden && f.version.version == "1.3" && f.change?.can == [.serial] && f.change?.files.map(\.name) == ["core.bin"])
        let c = AppDetector.incident(f).context; #expect(c["does"] == "reads your serial number" && c["file"] == "core.bin")
    }
    @Test func aClosedFolder() async {
        let mac = Mac(); mac.apps = nil; let w = AppWatch(file: nil, reader: mac.reader); await w.look(now: now); #expect(w.failed && w.memory.since == nil)
        mac.apps = [found("One", "1")]; await w.look(now: now); #expect(!w.failed && w.memory.here.count == 1)
        // A folder that cannot be read for a moment does not mean that all apps are gone.
        mac.apps = nil; await w.look(now: now); #expect(w.memory.here.count == 1)
    }
}

@MainActor @Suite("What App Check says") struct AppWordsTests {
    private var all: [AlertGroup] { AppSamples.incidents.map { AlertGroup(id: $0.signature, incidents: [$0]) } }

    @Test func menuCards() throws {
        let items = all.map { ($0, AlertText.make($0, now: now)) }
        #expect(items.map(\.1.row) == ["Quick Note has a new maker", "Nimbus hides something new", "Window Buddy is new here"])
        #expect(items.map(\.1.sub) == ["A person signs it now, not Brightside Software", "Its update brought a scrambled file, and reads your serial number", "One person made it, and it can watch your keyboard"])
        #expect(all.map { AlertButton.first(for: $0).map(\.label) } == [["See details", "I know about this"], ["See details", "That is fine"], ["See details", "I know this app"]])
        #expect(all.allSatisfy { AppText.card($0) != nil && $0.lead.severity == .watch })
    }
    @Test func pages() {
        func page(_ r: AppRecord, _ x: AppStory.More = .init(apple: true, asked: true)) -> AppStory { var m = memory(); m.apps[r.id] = r; return .make(r, m, x, now: AppSamples.now) }
        let n = page(AppSamples.nimbus()); #expect(n.question == "This update brought something hidden" && n.subtitle == "Version 4.1, updated today at 9:12 AM" && n.head == "What changed from 4.0 to 4.1" && n.pill.text == "4.1 is not like 4.0")
        #expect(n.text == "Nimbus 4.1 has a scrambled file, and its code can now read your Mac\u{2019}s serial number. Version 4.0 had neither."); #expect(n.lines.map(\.title) == ["A new scrambled file", "Read the serial number of this Mac", "Count key presses and clicks", "Still Nimbus Labs, Inc."])
        let q = page(AppSamples.note()); #expect(q.text == "Until today a company signed it. Now it is one person. Apps get sold, but Pulse cannot tell if that is what happened."); #expect(q.lines.map(\.who) == ["Before", "Now", "Apple", "It can do"] && q.lines[0].text == "A company. It signed versions 3.0 and 3.1.")
        let b = page(AppSamples.buddy()); #expect(b.question == "One person made this, and it can watch your keyboard" && b.subtitle == "New on this Mac today at 2:05 PM" && b.dots.isEmpty)
        #expect(page(AppSamples.nimbus(true)).buttons.map(\.label) == ["Undo"])
        // Whatever is known, the words are whole sentences.
        for r in Array(AppSamples.memory(more: true).apps.values) + [AppSamples.nimbus(true), AppSamples.note(true), AppSamples.buddy(true)] { for x in [AppStory.More(), .init(apple: false, asked: true, host: "x.example", agent: "Safari", came: now), .init(asked: true, agent: "Mail")] {
            let p = page(r, x), words = [p.title, p.subtitle, p.question, p.text, p.head, p.pill.text] + p.lines.flatMap { [$0.title, $0.text, $0.word] } + (p.why + p.tips).flatMap { [$0.title, $0.text] } + p.plates.map(\.word)
            #expect(!words.contains { $0.isEmpty && p.lines.isEmpty || $0.contains("  ") || $0.contains("..") || $0.contains("nil") || $0.contains("\u{2014}") || $0.contains("Optional") }, "\(r.name): \(words)"); #expect(p.plates.count == 3 && !p.lines.isEmpty)
        } }
    }
    @Test func afterUpdates() {
        let calm = AppNews(AppSamples.memory(odd: false), now: AppSamples.now); #expect(calm.title == "Nothing hidden in your updates" && calm.text == "9 updates in the past 2 weeks, all from the same makers as before." && !calm.warm)
        #expect(calm.rows.map(\.word) == ["1 new thing", "1 new thing", "Same", "Same"] && calm.rows.last?.sub == "and 4 more apps" && calm.rows[2].sub == "2 updates")
        let odd = AppNews(AppSamples.memory(), now: AppSamples.now); #expect(odd.title == "2 updates to look at" && odd.warm && odd.rows.prefix(2).allSatisfy { $0.word == "To look at" })
        var one = AppSamples.memory(); one.apps["sample.Nimbus"] = AppSamples.nimbus(true); let o = AppNews(one, now: AppSamples.now); #expect(o.title == "Quick Note has a new maker" && o.text == "The other 10 updates in the past 2 weeks look fine.")
        one.apps["sample.Quick Note"] = AppSamples.note(true); #expect(AppNews(one, now: AppSamples.now).text.hasSuffix("you said that Nimbus and Quick Note are fine."))
        for w in [400.0, 834] { let s = AppNews.spots(odd.updates, now: AppSamples.now, width: w).filter { $0.up != nil }; #expect(s.contains { $0.name == "Nimbus" } && s.contains { $0.name == "Quick Note" }, "what needs a look always has its icon")
            for (k, a) in s.enumerated() { for b in s.dropFirst(k + 1) { let dx = abs((a.x - b.x) * w + a.aside - b.aside), dy = abs(a.up! - b.up!); #expect(dx > 24 || dy > 34 && dx > 8, "\(a.name) covers \(b.name)") } } }
    }
    @Test func theList() {
        let m = AppSamples.memory(more: true), l = m.list(.all, now: AppSamples.now); #expect(l.prefix(2).map(\.app.name) == ["Nimbus", "Quick Note"] && l[2].app.name == "Atlas")
        #expect(m.list(.look, now: AppSamples.now).count == 2 && m.list(.nobody, now: AppSamples.now).map(\.app.name) == ["Old Tool"]); #expect(m.list(.all, "dana", now: AppSamples.now).map(\.app.name) == ["Quick Note"] && m.list(.all, "zzz", now: AppSamples.now).isEmpty)
        let n = l[0]; #expect(AppLine.sub(n.app, n.state, now: AppSamples.now)?.text == "Hidden file in 4.1" && AppLine.hot(n.app, n.state) == [.keyboard, .serial]); #expect(AppLine.by(l[1].app, l[1].state).sub == "New maker, a person")
    }
    @Test func theWayBack() {
        let r = PulseRouter(); r.go(.alerts); r.open(.appCheck) { $0.apps = AppWhere(app: "x") }; #expect(r.apps.app == "x"); r.back(); #expect(r.page == .alerts && r.apps == AppWhere())
        r.go(.appCheck); r.apps.app = "x"; #expect(r.cameFrom?.page == .appCheck); r.back(); #expect(r.apps.app == nil)
        r.apps.app = "x"; r.open(.appCheck) { $0.checkURL = URL(fileURLWithPath: "/x.app") }; #expect(r.apps.tab == .file && r.apps.app == nil); r.back(); #expect(r.apps.app == "x" && r.apps.tab == .apps)
    }
    @Test func aLetterToTheMaker() { let r = AppSamples.nimbus(); let t = AppStory.letter(r, r.changes.last!); #expect(t.contains("Version 4.1") && t.contains("\u{201C}core.bin\u{201D}, 248 KB") && t.contains("read a Mac\u{2019}s serial number")) }
    @Test func searching() { #expect(AppText.lookUp("Nimbus & Co 4.1")?.absoluteString.contains("Nimbus%20") == true); #expect(AppText.lookUp("a&b=c")?.query(percentEncoded: true)?.contains("a%26b") == true) }
}
