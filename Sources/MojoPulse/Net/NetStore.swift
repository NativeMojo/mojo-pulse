import AIModel
import Foundation
import SQLite3

/// What each app did on the network, kept in a file of its own so it can be
/// measured, limited and cleared by itself. It holds which servers, when and
/// how much; never what was sent.
final class NetStore: @unchecked Sendable {
    enum Failure: Error { case open, sql(String) }
    private let db: OpaquePointer, lock = NSRecursiveLock()
    private var appIDs: [String: Int64] = [:], addrIDs: [String: Int64] = [:], wayIDs: [NetWay: Int64] = [:]
    /// Ten-minute steps are kept for two days, hours for as long as chosen.
    static let fine = 49 * 3600.0

    static func url() throws -> URL { try Database.storageURL().deletingLastPathComponent().appendingPathComponent("network.sqlite3") }

    init(at url: URL) throws {
        var h: OpaquePointer?
        guard sqlite3_open_v2(url.path, &h, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK, let h else { throw Failure.open }
        db = h
        // Other people who use this Mac have no business reading it.
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        try exec("PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL; PRAGMA auto_vacuum = INCREMENTAL;")
        try exec("""
            CREATE TABLE IF NOT EXISTS apps (id INTEGER PRIMARY KEY, key TEXT NOT NULL UNIQUE, name TEXT NOT NULL, path TEXT NOT NULL, maker TEXT NOT NULL DEFAULT '', started_by TEXT, first REAL NOT NULL, last REAL NOT NULL, ended REAL, slot INTEGER);
            CREATE TABLE IF NOT EXISTS addrs (id INTEGER PRIMARY KEY, ip TEXT NOT NULL UNIQUE, name TEXT, sure TEXT, city TEXT, region TEXT, country TEXT, code TEXT, lat REAL, lon REAL, org TEXT, host TEXT, flagged INTEGER NOT NULL DEFAULT 0, rented INTEGER NOT NULL DEFAULT 0, checked INTEGER NOT NULL DEFAULT 0, fine INTEGER NOT NULL DEFAULT 0);
            CREATE TABLE IF NOT EXISTS ways (id INTEGER PRIMARY KEY, kind INTEGER NOT NULL, name TEXT NOT NULL, UNIQUE (kind, name));
            CREATE TABLE IF NOT EXISTS pairs (app INTEGER, addr INTEGER, way INTEGER, port INTEGER, incoming INTEGER NOT NULL DEFAULT 0, first REAL, last REAL, PRIMARY KEY (app, addr, way)) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS steps (t INTEGER, app INTEGER, addr INTEGER, way INTEGER, rx INTEGER, tx INTEGER, PRIMARY KEY (t, app, addr, way)) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS hours (t INTEGER, app INTEGER, addr INTEGER, way INTEGER, rx INTEGER, tx INTEGER, PRIMARY KEY (t, app, addr, way)) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS events (id INTEGER PRIMARY KEY, day INTEGER, kind INTEGER, app TEXT, place TEXT, remote TEXT, at REAL, minutes INTEGER, bytes INTEGER, times REAL, unknown INTEGER, done INTEGER NOT NULL DEFAULT 0, UNIQUE (day, kind, app, place));
            CREATE TABLE IF NOT EXISTS facts (key TEXT PRIMARY KEY, value REAL);
            """)
        try begin()
    }
    deinit { sqlite3_close(db) }

    private func begin(now: Date = Date()) throws { try run("INSERT OR IGNORE INTO facts (key, value) VALUES ('since', ?)", now.timeIntervalSince1970) }

    // MARK: Saving

    /// Adds what was counted since the last time. All of it or nothing.
    func save(_ all: [Int: [TrafficKey: Bytes]], apps: [String: AppSeen], way: (TrafficKey) -> NetWay, now: Date = Date()) throws {
        guard !all.isEmpty else { return }
        try together {
            for (step, one) in all { for (k, b) in one {
                let seen = apps[k.app], at = min(now.timeIntervalSince1970, Double((step + 1) * TrafficStep.seconds)), a = try id(app: k.app, name: seen?.id.name ?? (k.app as NSString).lastPathComponent, path: seen?.path ?? "", at: at), r = try id(address: k.remote), w = try id(way(k))
                for (table, t) in [("steps", step), ("hours", step * TrafficStep.seconds / 3600)] {
                    try run("INSERT INTO \(table) (t, app, addr, way, rx, tx) VALUES (?, ?, ?, ?, ?, ?) ON CONFLICT DO UPDATE SET rx = rx + excluded.rx, tx = tx + excluded.tx", t, a, r, w, Int64(clamping: b.rx), Int64(clamping: b.tx))
                }
                try run("INSERT INTO pairs (app, addr, way, port, incoming, first, last) VALUES (?, ?, ?, ?, ?, ?, ?) ON CONFLICT DO UPDATE SET last = max(last, excluded.last), port = excluded.port", a, r, w, k.port, k.incoming ? 1 : 0, at, at)
                try run("UPDATE apps SET last = max(last, ?), ended = NULL WHERE id = ?", at, a)
            } }
        }
    }

    private func id(app key: String, name: String, path: String, at: Double) throws -> Int64 {
        if let i = appIDs[key] { return i }
        try run("INSERT INTO apps (key, name, path, first, last) VALUES (?, ?, ?, ?, ?) ON CONFLICT DO UPDATE SET name = excluded.name, path = excluded.path", key, name, path, at, at)
        let i = try one("SELECT id FROM apps WHERE key = ?", key); appIDs[key] = i; return i
    }
    private func id(address ip: String) throws -> Int64 {
        if let i = addrIDs[ip] { return i }
        try run("INSERT OR IGNORE INTO addrs (ip) VALUES (?)", ip)
        let i = try one("SELECT id FROM addrs WHERE ip = ?", ip); if addrIDs.count > 20_000 { addrIDs = [:] }; addrIDs[ip] = i; return i
    }
    private func id(_ w: NetWay) throws -> Int64 {
        if let i = wayIDs[w] { return i }
        try run("INSERT OR IGNORE INTO ways (kind, name) VALUES (?, ?)", w.kind.rawValue, w.name)
        let i = try one("SELECT id FROM ways WHERE kind = ? AND name = ?", w.kind.rawValue, w.name); wayIDs[w] = i; return i
    }

    func set(maker: NetApp.Maker, startedBy: String?, app: String) throws { try run("UPDATE apps SET maker = ?, started_by = coalesce(?, started_by) WHERE key = ?", maker.code, startedBy, app) }
    func set(ended: Date?, app: String) throws { try run("UPDATE apps SET ended = ? WHERE key = ?", ended?.timeIntervalSince1970, app) }
    func set(slot: Int?, app: String) throws { try run("UPDATE apps SET slot = ? WHERE key = ?", slot, app) }
    func set(_ p: NetPlace, ip: String) throws {
        try run("UPDATE addrs SET name = ?, sure = ?, city = ?, region = ?, country = ?, code = ?, lat = ?, lon = ?, org = ?, host = ?, flagged = ?, rented = ?, checked = ? WHERE ip = ?",
                p.name, p.sure.rawValue, p.city, p.region, p.country, p.code, p.lat, p.lon, p.org, p.host, p.flagged ? 1 : 0, p.rented ? 1 : 0, p.checked ? 1 : 0, ip)
    }
    /// "Not a problem": the addresses, and everything that was said about them.
    func set(fine: Bool, ips: [String]) throws {
        try together { for ip in ips { try run("UPDATE addrs SET fine = ? WHERE ip = ?", fine ? 1 : 0, ip); try run("UPDATE events SET done = ? WHERE remote = ?", fine ? 1 : 0, ip) } }
    }
    func note(_ e: NetEvent) throws {
        try run("INSERT INTO events (day, kind, app, place, remote, at, minutes, bytes, times, unknown) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT DO UPDATE SET bytes = max(bytes, excluded.bytes), minutes = max(minutes, excluded.minutes), times = max(times, excluded.times), unknown = excluded.unknown",
                Int(Calendar.current.startOfDay(for: e.at).timeIntervalSince1970), e.kind.rawValue, e.app, e.place, e.remote, e.at.timeIntervalSince1970, e.minutes, Int64(clamping: e.bytes), e.times, e.unknown ? 1 : 0)
    }

    // MARK: Reading

    func book(now: Date = Date()) throws -> NetBook {
        var b = NetBook()
        try each("SELECT key, name, path, maker, started_by, first, last, ended, slot FROM apps") { r in
            b.apps[r.text(0)] = NetApp(key: r.text(0), name: r.text(1), path: r.text(2), maker: .init(code: r.text(3)), startedBy: r.maybe(4), first: r.date(5), last: r.date(6), ended: r.null(7) ? nil : r.date(7), slot: r.null(8) ? nil : Int(r.int(8)))
        }
        try each("SELECT ip, name, sure, city, region, country, code, lat, lon, org, host, flagged, rented, checked, fine FROM addrs") { r in
            let ip = r.text(0)
            b.places[ip] = NetPlace(name: r.maybe(1) ?? (ip.isEmpty ? "Many addresses" : ip), sure: r.maybe(2).flatMap(Place.Sure.init) ?? .unknown, city: r.maybe(3), region: r.maybe(4), country: r.maybe(5), code: r.maybe(6), lat: r.null(7) ? nil : r.real(7), lon: r.null(8) ? nil : r.real(8),
                                    org: r.maybe(9), host: r.maybe(10), flagged: r.int(11) == 1, rented: r.int(12) == 1, checked: r.int(13) == 1, fine: r.int(14) == 1, local: !ip.isEmpty && !IPClass.isPublic(ip))
        }
        try each("SELECT id, kind, app, place, remote, at, minutes, bytes, times, unknown, done FROM events WHERE at > ? ORDER BY at DESC", now.timeIntervalSince1970 - 30 * 86400) { r in
            guard let k = NetEvent.Kind(rawValue: Int(r.int(1))) else { return }
            b.events.append(NetEvent(id: r.int(0), kind: k, app: r.text(2), place: r.text(3), remote: r.text(4), at: r.date(5), minutes: Int(r.int(6)), bytes: UInt64(max(0, r.int(7))), times: r.real(8), unknown: r.int(9) == 1, done: r.int(10) == 1))
        }
        try each("SELECT value FROM facts WHERE key = 'since'") { b.since = $0.date(0) }
        // Days are the user's own, so hours are added up here and not in the file.
        let starts = NetSpan.days(30, now: now)
        try each("SELECT h.t, a.key, sum(h.rx), sum(h.tx) FROM hours h JOIN apps a ON a.id = h.app JOIN ways w ON w.id = h.way WHERE h.t >= ? AND w.kind != 2 GROUP BY h.t, h.app", Int(starts[0].timeIntervalSince1970) / 3600) { r in
            let t = Date(timeIntervalSince1970: Double(r.int(0)) * 3600); guard let d = starts.lastIndex(where: { $0 <= t.addingTimeInterval(1800) }) else { return }
            b.days[r.text(1), default: Array(repeating: Bytes(), count: 30)][d].add(r.bytes(2))
        }
        try each("SELECT a.key, r.ip, r.name, min(p.first), min(p.way IN (SELECT id FROM ways WHERE kind = 2)) FROM pairs p JOIN apps a ON a.id = p.app JOIN addrs r ON r.id = p.addr GROUP BY p.app, p.addr") { r in
            let n = r.maybe(2) ?? r.text(1); if r.int(4) == 0 { b.used[r.text(0), default: []].insert(n) }; b.firstSeen[n] = min(b.firstSeen[n] ?? r.date(3), r.date(3))
        }
        try each("SELECT (SELECT * FROM pragma_page_count()) * (SELECT * FROM pragma_page_size())") { b.size = $0.int(0) }
        return b
    }

    /// Who reached what between two moments, added up. Hours are used for
    /// anything further back than the ten-minute steps go.
    func uses(from: Date, to: Date, app: String? = nil, now: Date = Date()) throws -> [NetUse] {
        let near = from >= now.addingTimeInterval(-Self.fine + 3600), size = near ? TrafficStep.seconds : 3600; var out: [NetUse] = []
        try each("""
            SELECT a.key, r.ip, w.kind, w.name, p.port, p.incoming, sum(u.rx), sum(u.tx), p.first, p.last FROM \(near ? "steps" : "hours") u JOIN apps a ON a.id = u.app JOIN addrs r ON r.id = u.addr JOIN ways w ON w.id = u.way
            LEFT JOIN pairs p ON p.app = u.app AND p.addr = u.addr AND p.way = u.way WHERE u.t >= ? AND u.t < ? AND (?3 IS NULL OR a.key = ?3) GROUP BY u.app, u.addr, u.way
            """, Int(from.timeIntervalSince1970) / size, Int((to.timeIntervalSince1970 / Double(size)).rounded(.up)), app) { r in
            out.append(NetUse(app: r.text(0), remote: r.text(1), way: NetWay(kind: .init(rawValue: Int(r.int(2))) ?? .direct, name: r.text(3)), port: Int(r.int(4)), bytes: r.bytes(6), incoming: r.int(5) == 1, first: r.null(8) ? nil : r.date(8), last: r.null(9) ? nil : r.date(9)))
        }
        return out
    }

    /// What each app moved in each part of a span.
    func series(_ s: NetSpan, app: String? = nil) throws -> [NetCell] {
        var out: [NetCell] = []; let fine = s.step < 3600, size = fine ? TrafficStep.seconds : 3600
        try each("SELECT u.t, a.key, w.kind, sum(u.rx), sum(u.tx) FROM \(fine ? "steps" : "hours") u JOIN apps a ON a.id = u.app JOIN ways w ON w.id = u.way WHERE u.t >= ? AND (?2 IS NULL OR a.key = ?2) GROUP BY u.t, u.app, w.kind",
                 Int(s.starts[0].timeIntervalSince1970) / size, app) { r in
            guard let i = s.index(of: Date(timeIntervalSince1970: Double(Int(r.int(0)) * size + size / 2))) else { return }
            out.append(NetCell(at: i, app: r.text(1), kind: .init(rawValue: Int(r.int(2))) ?? .direct, bytes: r.bytes(3)))
        }
        return out
    }

    /// One app's past 30 days by the hour.
    func hours(app: String, now: Date = Date()) throws -> [NetHour] {
        var out: [NetHour] = []
        try each("SELECT h.t, w.kind = 2, sum(h.rx), sum(h.tx) FROM hours h JOIN apps a ON a.id = h.app JOIN ways w ON w.id = h.way WHERE a.key = ? AND h.t >= ? GROUP BY h.t, w.kind = 2 ORDER BY h.t", app, Int(NetSpan.days(30, now: now)[0].timeIntervalSince1970) / 3600) { r in
            out.append(NetHour(at: Date(timeIntervalSince1970: Double(r.int(0)) * 3600), local: r.int(1) == 1, bytes: r.bytes(2)))
        }
        return out
    }
    /// Something went through a VPN around then, so going straight out was a choice.
    func usedVPN(around t: Date) throws -> Bool { let h = Int(t.timeIntervalSince1970) / 3600; return try one("SELECT EXISTS (SELECT 1 FROM hours h JOIN ways w ON w.id = h.way WHERE w.kind = 0 AND h.t BETWEEN ? AND ?)", h - 1, h + 1) == 1 }

    /// When an app or a place was first used, however long ago, by address.
    func pairs(app: String? = nil) throws -> [NetUse] {
        var out: [NetUse] = []
        try each("SELECT a.key, r.ip, w.kind, w.name, p.port, p.incoming, p.first, p.last FROM pairs p JOIN apps a ON a.id = p.app JOIN addrs r ON r.id = p.addr JOIN ways w ON w.id = p.way WHERE (?1 IS NULL OR a.key = ?1)", app) { r in
            out.append(NetUse(app: r.text(0), remote: r.text(1), way: NetWay(kind: .init(rawValue: Int(r.int(2))) ?? .direct, name: r.text(3)), port: Int(r.int(4)), incoming: r.int(5) == 1, first: r.date(6), last: r.date(7)))
        }
        return out
    }

    // MARK: Forgetting

    /// Drops what is older than the user wants kept. A place that is still in
    /// use keeps the day it was first used, even when its address changed.
    func prune(keep days: Int, now: Date = Date()) throws {
        let t = now.timeIntervalSince1970, old = t - Double(days) * 86400
        try together {
            try run("DELETE FROM steps WHERE t < ?", Int(t - Self.fine) / TrafficStep.seconds)
            try run("DELETE FROM hours WHERE t < ?", Int(old) / 3600)
            try run("""
                UPDATE pairs SET first = min(first, coalesce((SELECT min(o.first) FROM pairs o JOIN addrs x ON x.id = o.addr JOIN addrs y ON y.id = pairs.addr WHERE o.app = pairs.app AND o.last < ?1 AND x.name IS NOT NULL AND x.name != x.ip AND x.name = y.name), first)) WHERE last >= ?1
                """, old)
            try run("DELETE FROM pairs WHERE last < ?", old); try run("DELETE FROM events WHERE at < ?", old)
            try run("DELETE FROM apps WHERE id NOT IN (SELECT app FROM pairs) AND id NOT IN (SELECT app FROM hours)")
            try run("DELETE FROM addrs WHERE fine = 0 AND id NOT IN (SELECT addr FROM pairs) AND id NOT IN (SELECT addr FROM hours) AND id NOT IN (SELECT addr FROM steps)")
            appIDs = [:]; addrIDs = [:]
        }
        try? exec("PRAGMA incremental_vacuum;")
    }

    /// Everything, for good. What the user called fine goes too.
    func clear(now: Date = Date()) throws {
        try together { for t in ["steps", "hours", "pairs", "events", "apps", "addrs", "ways", "facts"] { try run("DELETE FROM \(t)") }; appIDs = [:]; addrIDs = [:]; wayIDs = [:]; try begin(now: now) }
        try exec("PRAGMA wal_checkpoint(TRUNCATE); VACUUM; PRAGMA wal_checkpoint(TRUNCATE);")
    }

    // MARK: SQLite

    struct Row { fileprivate let s: OpaquePointer
        func int(_ i: Int32) -> Int64 { sqlite3_column_int64(s, i) }
        func real(_ i: Int32) -> Double { sqlite3_column_double(s, i) }
        func null(_ i: Int32) -> Bool { sqlite3_column_type(s, i) == SQLITE_NULL }
        func text(_ i: Int32) -> String { sqlite3_column_text(s, i).map { String(cString: $0) } ?? "" }
        func maybe(_ i: Int32) -> String? { null(i) ? nil : text(i) }
        func date(_ i: Int32) -> Date { Date(timeIntervalSince1970: real(i)) }
        func bytes(_ i: Int32) -> Bytes { Bytes(rx: UInt64(max(0, int(i))), tx: UInt64(max(0, int(i + 1)))) }
    }
    private func problem() -> Failure { .sql(String(cString: sqlite3_errmsg(db))) }
    private func exec(_ sql: String) throws { lock.lock(); defer { lock.unlock() }; guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw problem() } }
    private func together(_ work: () throws -> Void) throws {
        lock.lock(); defer { lock.unlock() }; try exec("BEGIN IMMEDIATE")
        do { try work(); try exec("COMMIT") } catch { try? exec("ROLLBACK"); appIDs = [:]; addrIDs = [:]; wayIDs = [:]; throw error }
    }
    private var ready: [String: OpaquePointer] = [:]
    private func prepare(_ sql: String, _ values: [Any?]) throws -> OpaquePointer {
        var s = ready[sql]
        if s == nil { guard sqlite3_prepare_v2(db, sql, -1, &s, nil) == SQLITE_OK else { throw problem() }; ready[sql] = s }
        sqlite3_reset(s); sqlite3_clear_bindings(s)
        for (i, v) in values.enumerated() {
            let n = Int32(i + 1)
            switch v {
            case let x as Int: sqlite3_bind_int64(s, n, Int64(x)); case let x as Int64: sqlite3_bind_int64(s, n, x); case let x as Double: sqlite3_bind_double(s, n, x)
            case let x as String: sqlite3_bind_text(s, n, x, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)); default: sqlite3_bind_null(s, n)
            }
        }
        return s!
    }
    private func run(_ sql: String, _ values: Any?...) throws { lock.lock(); defer { lock.unlock() }; let s = try prepare(sql, values); defer { sqlite3_reset(s) }; guard sqlite3_step(s) == SQLITE_DONE else { throw problem() } }
    private func each(_ sql: String, _ values: Any?..., row: (Row) -> Void) throws {
        lock.lock(); defer { lock.unlock() }; let s = try prepare(sql, values); defer { sqlite3_reset(s) }
        while true { switch sqlite3_step(s) { case SQLITE_ROW: row(Row(s: s)); case SQLITE_DONE: return; default: throw problem() } }
    }
    #if DEBUG
    func sample(_ sql: String, _ v: Any?...) throws { lock.lock(); defer { lock.unlock() }; let s = try prepare(sql, v); defer { sqlite3_reset(s) }; guard sqlite3_step(s) == SQLITE_DONE else { throw problem() } }
    #endif
    private func one(_ sql: String, _ values: Any?...) throws -> Int64 { lock.lock(); defer { lock.unlock() }; let s = try prepare(sql, values); defer { sqlite3_reset(s) }; guard sqlite3_step(s) == SQLITE_ROW else { throw problem() }; return sqlite3_column_int64(s, 0) }
}

/// The size of one saved step.
enum TrafficStep { static let seconds = 600 }

/// One app in one part of a chart.
struct NetCell: Equatable, Sendable { var at: Int, app: String, kind: NetWay.Kind, bytes: Bytes }

/// A stretch of time in equal parts, newest last.
struct NetSpan: Equatable, Sendable {
    enum Length: Int, Sendable, CaseIterable, Hashable { case hour, day, week, month }
    var length: Length, step: TimeInterval, starts: [Date], end: Date

    static func make(_ l: Length, now: Date = Date(), calendar: Calendar = .current) -> NetSpan {
        let t = now.timeIntervalSince1970
        func even(_ size: Double, _ n: Int) -> NetSpan { let last = (t / size).rounded(.down) * size; return NetSpan(length: l, step: size, starts: (0..<n).map { Date(timeIntervalSince1970: last - Double(n - 1 - $0) * size) }, end: now) }
        switch l {
        case .hour: return even(60, 60)
        case .day: return even(Double(TrafficStep.seconds), 144)
        case .week: return even(3600, 168)
        case .month: return NetSpan(length: l, step: 86400, starts: days(30, now: now, calendar: calendar), end: now)
        }
    }
    static func days(_ n: Int, now: Date, calendar: Calendar = .current) -> [Date] {
        let today = calendar.startOfDay(for: now); return (0..<n).map { calendar.date(byAdding: .day, value: $0 - n + 1, to: today) ?? today.addingTimeInterval(Double($0 - n + 1) * 86400) }
    }
    var count: Int { starts.count }
    func start(_ i: Int) -> Date { starts[max(0, min(i, count - 1))] }
    func finish(_ i: Int) -> Date { i + 1 < count ? starts[i + 1] : length == .month ? starts[count - 1].addingTimeInterval(86400) : starts[count - 1].addingTimeInterval(step) }
    func index(of d: Date) -> Int? {
        guard d >= starts[0], d < finish(count - 1) else { return nil }
        if length != .month { return min(count - 1, Int(d.timeIntervalSince(starts[0]) / step)) }
        return starts.lastIndex { $0 <= d }
    }
}
