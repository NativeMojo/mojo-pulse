import AppKit

// Hidden diagnostic: `MojoPulse --appcheck <path>` prints the App Check
// report for a file and exits — no UI, no app lifecycle. Used to verify the
// engine against real files; also the seed of a future scriptable interface.
if CommandLine.arguments.count >= 3, CommandLine.arguments[1] == "--appcheck" {
    let path = CommandLine.arguments[2]
    guard var target = AppCheckEngine.resolve(url: URL(fileURLWithPath: path)) else {
        print("appcheck: can't check \(path)")
        exit(1)
    }
    // Disk images: retarget to the payload inside, exactly like the window.
    var container: AppCheckContainer?
    var dmgMount: String?
    if target.kind == .dmg, let (m, payload) = AppCheckEngine.dmgAttach(target.url) {
        if let payload, let inner = AppCheckEngine.resolve(url: payload) {
            dmgMount = m
            container = AppCheckEngine.container(forDMG: target.url)
            target = inner
        } else {
            AppCheckEngine.dmgDetach(m)
        }
    }
    if let c = container {
        print("container: \(c.fileName) — image signer: \(c.imageSigner), quarantined: \(c.quarantine != nil)")
    }
    print("== \(target.displayName) [\(target.kind.rawValue)]")
    let signing = AppCheckEngine.signing(target)
    print("signer: \(signing.trust.label.display)  team: \(signing.trust.teamID ?? "—")  notarized: \(signing.trust.notarized)  hardened: \(signing.trust.hardenedRuntime)")
    print("chain: \(signing.chain.joined(separator: " → "))")
    if let when = signing.signedOn { print("signed on: \(when)") }
    let integrity = AppCheckEngine.integrity(target)
    print("integrity: \(integrity.intact.map(String.init(describing:)) ?? "n/a") — \(integrity.detail)")
    let gatekeeper = AppCheckEngine.gatekeeper(target)
    print("gatekeeper: \(gatekeeper.accepted.map(String.init(describing:)) ?? "n/a") (\(gatekeeper.sourceNote))")
    if let q = AppCheckEngine.quarantine(target) {
        print("quarantine: agent=\(q.agent ?? "—") host=\(q.sourceHost ?? "—") approved=\(q.approved)")
    } else {
        print("quarantine: none")
    }
    let caps = AppCheckEngine.capabilities(target)
    print("sandboxed: \(caps.sandboxed.map(String.init(describing:)) ?? "n/a")  privacy entries: \(caps.entries.map(\.name).joined(separator: ", "))")
    let inside = AppCheckEngine.inside(target)
    print("arch: \(inside.architectures.joined(separator: "+"))  tech: \(inside.techStack ?? "—")  fw: \(inside.frameworks.count)  xpc: \(inside.xpcServices)  login: \(inside.loginItems)  size: \(inside.bundleSizeBytes ?? 0)")
    let net = AppCheckEngine.network(target, caps: caps)
    print("network: \(net.accessNote)")
    print("domains (\(net.domains.count)): \(net.domains.prefix(10).map { "\($0.domain)×\($0.hits)" }.joined(separator: " "))\(net.truncated ? " [truncated scan]" : "")")
    if let sha = AppCheckEngine.sha256(target) { print("sha256: \(sha)") }
    if let r = AppCheckEngine.running(target) {
        print("running: pid \(r.pid) since \(r.started), \(r.connections.count) connections")
    }
    let verdict = AppCheckEngine.verdict(
        target: target, signing: signing, integrity: integrity, gatekeeper: gatekeeper,
        quarantine: container?.quarantine ?? AppCheckEngine.quarantine(target), caps: caps, inside: inside,
        running: AppCheckEngine.running(target)
    )
    print("VERDICT: \(verdict.tier.pill)")
    print("  \(verdict.sentence)")
    for r in verdict.reasons { print("  [\(r.weight)] \(r.text)") }
    if let dmgMount { AppCheckEngine.dmgDetach(dmgMount) }
    exit(0)
}

#if DEBUG
if let folder = UpdateTrial.folder { UpdateTrial.run(in: folder) }
// `MojoPulse --render <folder> --db <copy of the database> [page …]` draws
// pages of the Pulse window to image files and exits. Debug builds only.
if CommandLine.arguments.count >= 5, CommandLine.arguments[1] == "--render" {
    PagePreview.run(folder: CommandLine.arguments[2], database: CommandLine.arguments[4], pages: Array(CommandLine.arguments.dropFirst(5)))
}
// `MojoPulse --film <folder> <name> …` films scenes with made-up data for the website.
if CommandLine.arguments.count >= 4, CommandLine.arguments[1] == "--film" {
    Film.run(folder: CommandLine.arguments[2], names: Array(CommandLine.arguments.dropFirst(3)))
}
#endif

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
