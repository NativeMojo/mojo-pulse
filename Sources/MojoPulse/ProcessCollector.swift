import AIModel
import Foundation

// MARK: - Snapshot types

/// One process as seen by `ps`: PID, display name, %CPU (of a single core, so
/// a multithreaded app can exceed 100%, matching Activity Monitor), and
/// resident memory.
struct ProcInfo: Sendable, Equatable, Identifiable {
    let pid: Int
    let name: String
    let path: String
    let cpuPercent: Double
    let memoryBytes: UInt64
    /// Who launched this process — resolved from the ppid chain at sample
    /// time, while the whole tree is still alive (a lazy walk at display time
    /// finds dead parents). Only filled for the top-CPU and `hot` lists, which
    /// are what incidents name; everywhere else it stays `.unknown`.
    var launch: LaunchOrigin = .unknown

    var id: Int { pid }

    /// Apple system binaries live under /System, /usr, /bin, /sbin —
    /// WindowServer, kernel_task, mds, etc. We don't flag these as "runaway"
    /// because the user can't act on them (and kernel_task spinning is
    /// deliberate thermal management). /usr/local is excluded from the rule
    /// because that's where Intel Homebrew puts third-party tools.
    var isAppleSystem: Bool {
        if path.hasPrefix("/System/") || path.hasPrefix("/bin/") || path.hasPrefix("/sbin/") {
            return true
        }
        if path.hasPrefix("/usr/") && !path.hasPrefix("/usr/local/") {
            return true
        }
        return false
    }

    var cpuDisplay: String { String(format: "%.0f%%", cpuPercent) }

    var memoryDisplay: String {
        let gb = Double(memoryBytes) / 1_073_741_824
        if gb >= 1 { return String(format: "%.1f GB", gb) }
        let mb = Double(memoryBytes) / 1_048_576
        return String(format: "%.0f MB", mb)
    }
}

extension ProcInfo {
    /// The app the user knows it by: a helper has the name of its app.
    var appName: String { LaunchAttribution.outermostAppName(path) ?? name }
}

/// One process TREE folded to its root — Chrome plus its 100 helpers as a
/// single "Google Chrome" entry, the same fold the All Processes explorer
/// does. `root` is the tree's top process (under launchd), which is what a
/// click inspects; the totals sum the whole subtree.
struct ProcGroup: Sendable, Equatable, Identifiable {
    let root: ProcInfo
    let cpuPercent: Double
    let memoryBytes: UInt64
    let count: Int

    var id: Int { root.pid }
    var name: String { root.name }

    var cpuDisplay: String { String(format: "%.0f%%", cpuPercent) }
    var memoryDisplay: String {
        let gb = Double(memoryBytes) / 1_073_741_824
        if gb >= 1 { return String(format: "%.1f GB", gb) }
        return String(format: "%.0f MB", Double(memoryBytes) / 1_048_576)
    }
}

/// Top processes by CPU and by memory. `sampled` is false until the first real
/// sample (or whenever the collector is idle-gated and has cleared itself).
///
/// Two shapes on purpose: the flat per-process lists feed the detectors
/// (a runaway is a single process, and attribution should name the actual
/// culprit), while the folded groups feed the Top Processes UI (the user
/// thinks in apps, not helper processes).
struct ProcessSnapshot: Sendable, Equatable {
    var topByCPU: [ProcInfo]
    var topByMemory: [ProcInfo]
    var topGroupsByCPU: [ProcGroup]
    var topGroupsByMemory: [ProcGroup]
    /// Sum of every process's %CPU — used for the chart's "Other" slice.
    var totalCPUPercent: Double
    var sampled: Bool
    /// Every non-Apple process using at least `ProcessSampler.hotPercent` of a
    /// core, for the runaway detector. The top-5 list isn't enough: on a busy
    /// Mac a stuck process slips in and out of it.
    var hot: [ProcInfo] = []
    /// When this was measured. Ticks re-read the same snapshot several times.
    var sampledAt: Date? = nil
    /// How many processes there were.
    var count: Int? = nil
    /// Everything running, added up per app.
    var apps: [AppUse] = []

    static let empty = ProcessSnapshot(
        topByCPU: [], topByMemory: [],
        topGroupsByCPU: [], topGroupsByMemory: [],
        totalCPUPercent: 0, sampled: false)
}

// MARK: - ProcessCollector

/// Samples the per-process table so incidents can name the culprit ("CPU
/// pegged — Chrome at 180%") and the Top Processes panel can show what's heavy.
///
/// Uses `ps` rather than libproc on purpose: `proc_pidinfo` returns EPERM for
/// other users' processes (so it would miss root daemons like WindowServer and
/// kernel_task — common CPU hogs), whereas `ps` reads them all unprivileged and
/// reports %CPU already normalized to a single core.
///
/// Cost is gated: we only shell out when the system is actually busy (so an
/// incident is likely attributing a cause) or when a UI surface that shows
/// processes is open. Idle, it clears itself and spends nothing.
@MainActor
final class ProcessCollector: ObservableObject {
    @Published private(set) var current: ProcessSnapshot = .empty
    /// macOS did not answer the last time.
    @Published private(set) var failed = false
    /// Called with every new reading.
    var onSample: ((ProcessSnapshot) -> Void)?
    /// Something is kept from every reading, so there is one now and then even
    /// when nothing else asks for it.
    var keepsHistory = false

    /// Top processes is pinned to the screen: a reading every time the Mac's own
    /// numbers are read.
    var pinned = false

    private var sampling = false
    private var samplingStartedAt: Date?
    private var lastSampleAt: Date?
    private let top: Int
    private let settings: Settings

    init(settings: Settings, top: Int = 5) {
        self.settings = settings
        self.top = top
    }

    /// Sample when: the system is busy (incident attribution), a process view
    /// is open (`forced`), or runaway alerts are on (light periodic sampling so
    /// a single-core hog is caught even when aggregate CPU is low). The
    /// periodic case is throttled so idle cost stays tiny.
    func refreshIfNeeded(systemBusy: Bool, forced asked: Bool) {
        let forced = asked || pinned
        #if DEBUG
        if faked { return }
        #endif
        let periodic = settings.runawayAlertsEnabled
        guard systemBusy || forced || periodic || keepsHistory else {
            if current != .empty { current = .empty }
            return
        }
        // One sample in flight at a time — but self-heal if a previous one
        // somehow never completed, so the sampler (and the runaway alarm that
        // depends on it) can never go permanently silent.
        if sampling {
            if let started = samplingStartedAt, Date().timeIntervalSince(started) > 30 {
                NSLog("MojoPulse: process sample appears stuck (>30s) — restarting")
            } else {
                return
            }
        }
        // When only periodic (idle, no UI open), don't sample faster than ~8s,
        // or every half minute when only the history wants to know.
        if !(systemBusy || forced), let last = lastSampleAt, Date().timeIntervalSince(last) < (periodic ? 8 : 28) {
            return
        }
        sampling = true
        samplingStartedAt = Date()
        lastSampleAt = Date()
        let top = self.top
        Task.detached(priority: .utility) {
            let snap = ProcessSampler.sample(top: top)
            await MainActor.run { [weak self] in
                guard let self else { return }
                #if DEBUG
                // A reading that was under way must not replace an example.
                if self.faked { self.sampling = false; return }
                #endif
                // A failed read says nothing about the processes: keep the last
                // one rather than reporting that nothing is running.
                if let snap { self.current = snap; self.onSample?(snap) }
                if self.failed != (snap == nil) { self.failed = snap == nil }
                self.sampling = false
            }
        }
    }

    #if DEBUG
    private var faked = false
    /// Made-up numbers for drawing pages.
    func preview(_ s: ProcessSnapshot, failed: Bool = false) { faked = true; current = s; self.failed = failed }
    #endif
}

// MARK: - Sampler (off-main)

enum ProcessSampler {
    /// Where a process starts to matter to the runaway detector (and, once it
    /// has run away, stops).
    static let hotPercent = 50.0

    /// nil when the process table couldn't be read.
    static func sample(top: Int) -> ProcessSnapshot? {
        // pid/ppid/pcpu/rss/comm with empty headers (the `=` suffix suppresses
        // them). comm may contain spaces and comes last; the real executable
        // path comes from proc_pidpath (ps mangles unusual Unicode), with comm
        // as the fallback for processes the kernel won't let us query.
        guard let out = Shell.run("/bin/ps", ["-axo", "pid=,ppid=,pcpu=,rss=,comm="]), !out.isEmpty else {
            return nil
        }
        let sampledAt = Date()

        var procs: [ProcInfo] = []
        var ppidByPID: [Int: Int] = [:]
        var totalCPU = 0.0
        for line in out.split(separator: "\n") {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count >= 5,
                  let pid = Int(parts[0]),
                  let ppid = Int(parts[1]),
                  let cpu = Double(parts[2]),
                  let rssKB = UInt64(parts[3]) else { continue }
            let comm = parts[4...].joined(separator: " ")
            let path = ProcessPath.resolveForDisplay(pid: pid, fallback: comm)
            let name = (path as NSString).lastPathComponent
            ppidByPID[pid] = ppid
            totalCPU += cpu
            procs.append(ProcInfo(
                pid: pid,
                name: name.isEmpty ? path : name,
                path: path,
                cpuPercent: cpu,
                memoryBytes: rssKB * 1024
            ))
        }

        // Attribute "who launched this" only for processes an incident may
        // name; the walk is dictionary lookups over the table we already have.
        // The interpreter argv peek inside (one targeted `ps`, at most once per
        // parent) is gated to plausible runaway candidates so the steady-state
        // sample stays a single ps call.
        let procByPID = Dictionary(procs.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        var scriptNames: [Int: String?] = [:]
        func attributed(_ p: ProcInfo) -> ProcInfo {
            var q = p
            q.launch = LaunchAttribution.resolve(
                pid: p.pid, name: p.name,
                procs: procByPID, parents: ppidByPID,
                refineInterpreters: p.cpuPercent >= 80 && !p.isAppleSystem,
                scriptNames: &scriptNames)
            return q
        }
        let sortedByCPU = procs.sorted { $0.cpuPercent > $1.cpuPercent }
        let byCPU = sortedByCPU.prefix(top).map(attributed)
        let hot = sortedByCPU.prefix { $0.cpuPercent >= hotPercent }.filter { !$0.isAppleSystem }.map(attributed)
        let byMem = Array(procs.sorted { $0.memoryBytes > $1.memoryBytes }.prefix(top))
        let roots = roots(procs, ppidByPID: ppidByPID)
        let groups = fold(procs, rootOf: roots)
        let gByCPU = Array(groups.sorted { $0.cpuPercent > $1.cpuPercent }.prefix(top))
        let gByMem = Array(groups.sorted { $0.memoryBytes > $1.memoryBytes }.prefix(top))
        return ProcessSnapshot(
            topByCPU: byCPU, topByMemory: byMem,
            topGroupsByCPU: gByCPU, topGroupsByMemory: gByMem,
            totalCPUPercent: totalCPU, sampled: true, hot: hot, sampledAt: sampledAt, count: procs.count,
            apps: AppUse.gather(procs, roots: roots, behind: { Int(table.behind(pid_t($0))) }))
    }
    private static let table = ProcessTable()

    /// Every process and its tree root: the ancestor directly under launchd.
    static func roots(_ procs: [ProcInfo], ppidByPID: [Int: Int]) -> [Int: Int] {
        let known = Set(procs.map(\.pid))
        var rootOf: [Int: Int] = [:]

        func root(of pid: Int) -> Int {
            if let cached = rootOf[pid] { return cached }
            var chain: [Int] = []
            var cur = pid
            var hops = 0   // cap guards pid-reuse cycles in a torn snapshot
            while hops < 64,
                  let pp = ppidByPID[cur], pp > 1, known.contains(pp),
                  rootOf[cur] == nil {
                chain.append(cur)
                cur = pp
                hops += 1
            }
            let r = rootOf[cur] ?? cur
            for member in chain { rootOf[member] = r }
            rootOf[pid] = r
            return r
        }
        for p in procs { _ = root(of: p.pid) }
        return rootOf
    }

    /// Fold every process into its tree root and sum the subtree — the same
    /// rollup the All Processes explorer shows for a collapsed parent, so both
    /// tools tell one story.
    private static func fold(_ procs: [ProcInfo], rootOf: [Int: Int]) -> [ProcGroup] {
        var cpuSum: [Int: Double] = [:]
        var memSum: [Int: UInt64] = [:]
        var countByRoot: [Int: Int] = [:]
        for p in procs {
            let r = rootOf[p.pid] ?? p.pid
            cpuSum[r, default: 0] += p.cpuPercent
            memSum[r, default: 0] += p.memoryBytes
            countByRoot[r, default: 0] += 1
        }

        var groups: [ProcGroup] = []
        for p in procs where rootOf[p.pid] == p.pid {
            groups.append(ProcGroup(
                root: p,
                cpuPercent: cpuSum[p.pid] ?? p.cpuPercent,
                memoryBytes: memSum[p.pid] ?? p.memoryBytes,
                count: countByRoot[p.pid] ?? 1
            ))
        }
        return groups
    }
}

// MARK: - Launch attribution

/// Who started a process. `.by` carries the display name of the nearest
/// *recognizable* ancestor — "Claude", "iTerm2", "make", "claude" — plus the
/// full chain for detail surfaces ("Claude ▸ zsh ▸ python3.12").
enum LaunchOrigin: Sendable, Equatable {
    /// Not resolved (not a top-CPU process, or the snapshot was torn).
    case unknown
    /// Sits directly under launchd with nothing recognizable en route — a
    /// background service, or an orphan whose launcher has already quit.
    case standalone
    case by(name: String, chain: String)
}

/// Resolves launch attribution from the ppid table a sample already holds.
///
/// The immediate parent is almost never the story — a Claude-spawned python
/// reads `python ← zsh ← node ← Claude Helper (Plugin) ← Claude`. So: walk
/// up, skip shell plumbing, and stop at the first ancestor a user would
/// recognize:
///
///   1. Anything inside a .app bundle → the OUTERMOST bundle's name (helpers
///      roll up to the app that ships them, same rule as AppBundle.bundleID),
///      so "Claude Helper (Plugin)" reads "Claude".
///   2. A bare interpreter (node, python, …) → the script it runs, peeked
///      from its argv ("node …/bin/claude" → "claude") — the binary name
///      alone says nothing.
///   3. Any other real tool (make, cargo, docker, …) → its own name.
enum LaunchAttribution {
    /// Shell and exec plumbing that launches things without being the story.
    private static let noise: Set<String> = [
        "zsh", "bash", "sh", "dash", "fish", "tcsh", "csh", "ksh",
        "login", "xpcproxy", "script", "env", "sudo", "nohup",
        "caffeinate", "arch", "stdbuf", "xargs", "tmux", "screen"
    ]

    static func resolve(
        pid: Int, name: String,
        procs: [Int: ProcInfo], parents: [Int: Int],
        refineInterpreters: Bool,
        scriptNames: inout [Int: String?]
    ) -> LaunchOrigin {
        var walked: [String] = []   // skipped plumbing, nearest-first

        // Chain reads root-first, launcher → plumbing → the process itself:
        // "Claude ▸ zsh ▸ python3.12". Middle-ellipsized so a deep tree
        // can't blow up a detail row.
        func finish(_ launcher: String) -> LaunchOrigin {
            var names = [launcher] + walked.reversed() + [name]
            if names.count > 5 { names = [names[0], "…"] + names.suffix(3) }
            return .by(name: launcher, chain: names.joined(separator: " ▸ "))
        }

        var cur = pid
        for _ in 0..<32 {   // cap guards pid-reuse cycles in a torn snapshot
            guard let pp = parents[cur] else { return .unknown }
            if pp <= 1 { return .standalone }
            guard let parent = procs[pp] else { return .unknown }
            cur = pp

            if let app = outermostAppName(parent.path) { return finish(app) }
            // Login shells report as "-zsh"; compare the bare name.
            let bare = (parent.name.hasPrefix("-") ? String(parent.name.dropFirst()) : parent.name)
            if noise.contains(bare.lowercased()) {
                walked.append(bare)
                continue
            }
            if ToolIdentity.isInterpreter(bare) {
                if refineInterpreters, scriptNames[pp] == nil {
                    scriptNames.updateValue(scriptName(pid: pp), forKey: pp)
                }
                let script = refineInterpreters ? scriptNames[pp] ?? nil : nil
                return finish(script ?? parent.name)
            }
            return finish(parent.name)
        }
        return .unknown
    }

    /// The OUTERMOST .app bundle name on a path — helpers nested inside an
    /// app ("…/Claude.app/…/Claude Helper (Plugin).app/…") roll up to the
    /// app the user actually knows.
    static func outermostAppName(_ path: String) -> String? {
        guard path.hasPrefix("/") else { return nil }
        return path.split(separator: "/").first { $0.hasSuffix(".app") }
            .map { String($0.dropLast(4)) }
    }

    /// The script an interpreter is running, from its argv — one tiny
    /// targeted `ps`, only ever reached for a near-runaway candidate.
    /// "node /Users/x/.local/bin/claude --resume" → "claude",
    /// "python -m http.server" → "http.server".
    private static func scriptName(pid: Int) -> String? {
        guard let raw = Shell.run("/bin/ps", ["-o", "command=", "-p", "\(pid)"]) else { return nil }
        let out = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !out.isEmpty else { return nil }
        let tokens = out.split(separator: " ").map(String.init)
        var i = 1
        while i < min(tokens.count, 10) {
            let t = tokens[i]
            if t == "-m" || t == "--module", i + 1 < tokens.count { return tokens[i + 1] }
            if t.hasPrefix("-") { i += 1; continue }
            let base = (t as NSString).lastPathComponent
            return base.isEmpty ? nil : base
        }
        return nil
    }
}
