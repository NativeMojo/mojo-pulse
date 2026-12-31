import CryptoKit
import Foundation
import Testing
@testable import MojoPulse

/// Reads the add-ons of this Mac and prints only counts and times: `PULSE_ADDONS=1 swift test --filter AddOnsLiveCheck`
@Suite struct AddOnsLiveCheck {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PULSE_ADDONS"] == "1")) func counts() {
        let r = PackReader(), t0 = Date()
        let projects = r.projects(), t1 = Date(), shared = r.shared(), t2 = Date()
        print("LIVE projects", projects.count, "spots", projects.reduce(0) { $0 + $1.spots.count }, "in", t1.timeIntervalSince(t0), "s; shared", shared.map { "\($0.id) \($0.spots.count)" }, t2.timeIntervalSince(t1), "s; closed", r.shut().count)
        var all: Set<PackLine> = [], slow: [(Double, Int)] = []
        for p in projects + shared { let a = Date(), n = p.spots.reduce(into: Set<PackLine>()) { $0.formUnion(PackReader.read($1)) }; all.formUnion(n); slow.append((Date().timeIntervalSince(a), n.count)) }
        print("LIVE packages", all.count, "names", Set(all.map(\.key)).count, "run at install", all.filter(\.runs).count, "in", Date().timeIntervalSince(t2), "s; slowest", slow.sorted { $0.0 > $1.0 }.prefix(5))
        for k in PackKind.allCases { print("LIVE", k.rawValue, all.filter { $0.kind == k }.count) }
        let t3 = Date(), a = AddOnReader(projects: projects.map(\.path)).all()
        print("LIVE add-ons", Dictionary(grouping: a, by: { "\($0.kind.rawValue) \($0.usedBy)" }).mapValues(\.count), "in", Date().timeIntervalSince(t3), "s; brew", r.brew()?.count ?? 0)
        print("LIVE tools with address", a.filter { $0.kind == .tool && $0.look.host != nil }.count, "package", a.filter { $0.look.package != nil }.count, "program", a.filter { $0.kind == .tool && $0.look.program != nil }.count, "nothing", a.filter { $0.kind == .tool && $0.look.host == nil && $0.look.runs == nil }.count)
        print("LIVE skills with scripts", a.filter { !($0.look.scripts ?? [:]).isEmpty }.count, "with addresses", a.filter { !($0.look.hosts ?? []).isEmpty }.count, "from GitHub", a.filter { $0.kind == .skill && $0.look.repo != nil }.count, "bytes kept", a.reduce(0) { $0 + ($1.look.says?.count ?? 0) })
    }

    /// A new version of Pulse takes over what the installed one remembers, on a copy, and must not see news in it: `PULSE_ADDONS_TAKEOVER=1`
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PULSE_ADDONS_TAKEOVER"] == "1")) @MainActor func takeover() async throws {
        let real = try Database.storageURL().deletingLastPathComponent(), dir = FileManager.default.temporaryDirectory.appendingPathComponent("pulse-live-\(UUID().uuidString)"); defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); for f in ["add-ons.json", "bad-list"] { try FileManager.default.copyItem(at: real.appendingPathComponent(f), to: dir.appendingPathComponent(f)) }
        let store = BadListStore(folder: dir.appendingPathComponent("bad-list"), send: { _ in throw URLError(.notConnectedToInternet) }), i = try #require(store.current()); print("LIVE takeover list", i.index.entries, "parts", i.files.count)
        let w = AddOnWatch(settings: nil, file: AddOnFile(url: dir.appendingPathComponent("add-ons.json")), list: store), was = w.memory; await w.look(walk: true)
        print("LIVE takeover add-ons", was.here.count, "→", w.memory.here.count, "packages", was.code, "→", w.memory.code, "places", was.sets.count, "→", w.memory.sets.count, "own shops", w.memory.sets.values.reduce(0) { $0 + ($1.own?.count ?? 0) }, "alerts", w.findings().count, "cases", w.memory.cases.count, "new changes", w.memory.addOns.values.reduce(0) { n, a in n + a.changes.count - (was.addOns[a.id]?.changes.count ?? 0) })
        #expect(w.findings().count <= was.openCases.count && w.memory.code > was.code * 9 / 10)
    }

    /// The whole way, with a real list, signed here with a key that is thrown away: `PULSE_ADDONS_LIST=/path/to/list.txt`
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PULSE_ADDONS_LIST"] != nil)) @MainActor func wholeWay() async throws {
        let file = URL(fileURLWithPath: ProcessInfo.processInfo.environment["PULSE_ADDONS_LIST"]!), dir = FileManager.default.temporaryDirectory.appendingPathComponent("pulse-live-\(UUID().uuidString)"), key = Curve25519.Signing.PrivateKey(); defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let real = try Data(contentsOf: file), page = Page()
        func seal(_ d: Data, _ made: Date) throws {
            let u = URL(string: "https://lists.example/\(made.timeIntervalSince1970)")!, e = JSONEncoder(); e.dateEncodingStrategy = .iso8601
            let p = try e.encode(BadList.Index(version: 1, made: made, entries: d.count(where: { $0 == 10 }) + 1, parts: [.init(url: u, sha256: SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined(), bytes: d.count)]))
            page.all = [u: d, BadList.address: try JSONEncoder().encode(BadList.Sealed(payload: p, key: "live", signature: key.signature(for: p)))]
        }
        try seal(real, Date())
        let store = BadListStore(folder: dir.appendingPathComponent("list"), keys: ["live": key.publicKey.rawRepresentation.base64EncodedString()], send: { r in (page.all[r.url!]!, HTTPURLResponse(url: r.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!) })
        let w = AddOnWatch(settings: nil, file: AddOnFile(url: dir.appendingPathComponent("memory.json")), list: store), t = Date(); func cpu() -> Double { var u = rusage(); getrusage(RUSAGE_SELF, &u); return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6 }
        await w.look(walk: true); print("LIVE first reading", Date().timeIntervalSince(t), "s,", w.memory.code, "packages,", w.memory.sets.count, "places,", w.memory.here.count, "add-ons")
        let t1 = Date(); await w.refreshList(); print("LIVE compared with", w.memory.list?.entries ?? 0, "in", Date().timeIntervalSince(t1), "s: bad", w.memory.cases.values.count(where: \.isSure), "name only", w.memory.cases.values.count { !$0.isSure }, "safe versions", w.memory.near.count, "alerts", w.findings().count)
        // One of this Mac's own packages, as if it were bad.
        let set = try #require(w.memory.sets.values.first { $0.isProject && $0.count > 20 }), l = set.lines[set.lines.count / 2].split(separator: "\t")
        try seal(real + Data("\n\(l[0])\t\(l[1])\t\(l[2])\tMAL-2026-0001".utf8), Date().addingTimeInterval(60)); w.tryAgain(); for _ in 0..<100 where w.findings().isEmpty { try await Task.sleep(for: .milliseconds(100)) }
        let c = try #require(w.memory.openCases.first); print("LIVE planted: found", w.findings().map(\.kind.rawValue), "in", c.places.count, "places, folder", c.places.allSatisfy { $0.folder != nil }, "keys", c.keys.count); #expect(w.memory.openCases.count == 1 && c.state == .bad)
        for c in w.memory.cases.values where !c.isSure { print("LIVE name only", c.entry.kind, c.entry.report, "places", c.places.count) }
        // Which part takes the time.
        func timed(_ n: String, _ f: () -> Void) { let a = cpu(); f(); print("LIVE part", n, cpu() - a) }
        let r = PackReader(), home = NSHomeDirectory(), ps = w.memory.sets.values.filter(\.isProject).map(\.path), reader = AddOnReader(home: home, projects: ps)
        timed("stamps") { for s in w.memory.sets.values { for x in s.spots { _ = PackReader.stamp(x) } } }; timed("tools") { _ = reader.tools() }; timed("skills") { _ = reader.skills() }; timed("starts") { _ = reader.starts() }; timed("editors") { _ = reader.editors() }; timed("brew") { _ = r.brew() }; timed("shut") { _ = r.shut() }; timed("current") { _ = store.current() }
        let m = w.memory; timed("equal") { _ = m == w.memory }; timed("encode") { _ = try? JSONEncoder().encode(m) }
        timed("count") { _ = Set(w.memory.sets.values.flatMap(\.lines)).count }
        let was = w.memory; await w.look(walk: false); print("LIVE changed sets", w.memory.sets.filter { was.sets[$0.key] != $0.value }.count, "of", w.memory.sets.count, "stamps only", w.memory.sets.filter { was.sets[$0.key]?.packs == $0.value.packs && was.sets[$0.key] != $0.value }.count, "gone spots", w.memory.sets.values.flatMap(\.spots).filter { PackReader.stamp($0) == nil }.count, "different", w.memory.sets.values.flatMap(\.spots).filter { PackReader.stamp($0) != $0.stamp }.map(\.kind.rawValue))
        // What it costs when nothing changed.
        let t2 = Date(), a = cpu(); for _ in 0..<5 { await w.look(walk: false) }; print("LIVE quiet look", (Date().timeIntervalSince(t2)) / 5, "s, CPU", (cpu() - a) / 5, "s"); let t3 = Date(), b = cpu(); await w.look(walk: true); print("LIVE full look", Date().timeIntervalSince(t3), "s, CPU", cpu() - b, "s")
        try await Task.sleep(for: .seconds(1)); print("LIVE memory file", (try? Data(contentsOf: dir.appendingPathComponent("memory.json")).count) ?? 0, "bytes"); #expect(w.memory.addOns.values.allSatisfy { $0.changes.isEmpty && $0.since == nil })
    }
    private final class Page: @unchecked Sendable { var all: [URL: Data] = [:] }
}
