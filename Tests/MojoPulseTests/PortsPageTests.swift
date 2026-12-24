import Foundation
import Testing
@testable import MojoPulse

private func port(_ name: String, _ port: Int, _ exposure: PortExposure = .network, apple: Bool = false, path: String? = nil) -> OpenPort {
    OpenPort(process: name, pid: 1, port: port, address: "*", exposure: exposure, isAppleSystem: apple, path: path)
}
private func rows(_ ports: [OpenPort]) -> [PortsReport.Row] { PortsReport.rows(ports) { PortsReport.status($0, listeners: [], incidents: [], allowed: []) } }

@Suite struct PortsPageTests {
    static let modern = """
    Active Internet connections (including servers)
    Proto Recv-Q Send-Q  Local Address          Foreign Address        (state)      rxbytes      txbytes  rhiwat  shiwat    process:pid    state  options           gencnt    flags   flags1 usecnt rtncnt fltrs
    tcp4       0      0  *.22                   *.*                    LISTEN             0            0  131072  131072          launchd:1      00100 00000006 0000000000000001 00000000 00000900      1      0 000000
    tcp6       0      0  fe80::1%lo0.8021       *.*                    LISTEN             0            0  131072  131072      My Server:812    00100 00000006 0000000000000002 00000000 00000800      1      0 000000
    tcp4       0      0  10.0.0.2.51000         1.2.3.4.443            ESTABLISHED        0            0  131072  131072            app:900    00102 00000008 0000000000000003 00000000 00000800      1      0 000000
    """
    static let older = """
    Active Internet connections (including servers)
    Proto Recv-Q Send-Q  Local Address          Foreign Address        (state)     rhiwat shiwat    pid   epid state  options
    tcp46      0      0  *.5900                 *.*                    LISTEN      131072 131072    321      0 00100 00000006
    """

    @Test("netstat rows are read by their heading")
    func netstat() {
        #expect(PortScanner.parseNetstat(Self.modern) == [
            .init(address: "*", port: 22, process: "launchd", pid: 1),
            .init(address: "fe80::1%lo0", port: 8021, process: "My Server", pid: 812),
        ])
        #expect(PortScanner.parseNetstat(Self.older) == [.init(address: "*", port: 5900, process: "", pid: 321)])
        #expect(PortScanner.parseNetstat("something else") == nil)
    }

    @Test("One row per app, ports in order, things to review first")
    func grouping() {
        let r = PortsReport.rows([port("zed", 90), port("zed", 80), port("abc", 1), port("zed", 7, .loopback)]) { $0.name == "zed" ? .review : .open }
        #expect(r.filter { $0.exposure == .network }.map(\.name) == ["zed", "abc"])
        #expect(r[0].ports == [80, 90])
        #expect(r.first { $0.exposure == .loopback }?.status == .local)
    }

    @Test("Names people know")
    func names() {
        #expect(PortsReport.displayName(port("launchd", 22, apple: true, path: "/sbin/launchd")) == "Remote login")
        #expect(PortsReport.displayName(port("2.1.7", 1, path: "/Users/me/.local/share/claude/versions/2.1.7")) == "claude")
        #expect(PortsReport.displayName(port("redis-server 127.0.0.1:6379", 6379, path: "/opt/homebrew/bin/redis-server 127.0.0.1:6379")) == "redis-server")
        #expect(PortsReport.displayName(port("python", 1, path: ".venv/bin/python")) == "python")
        #expect(PortsReport.plainTitle("My Server") == "My Server")
        #expect(PortsReport.displayName(port("node", 1)) == "node")
        // Someone else's program on that port is not the Mac's own feature.
        #expect(PortsReport.displayName(port("dropbear", 22, path: "/opt/dropbear")) == "dropbear")
        #expect(PortsReport.bundleRoot("/Applications/A.app/Contents/Helpers/B.app/Contents/MacOS/B") == "/Applications/A.app")
    }

    @Test("Status: alert, allowed, part of macOS, or none")
    func status() {
        let mine = rows([port("srv", 8080, path: "/x/srv")])[0]
        let sig = "security:listener:srv:8080"
        let item = ListenerItem(process: "srv", port: 8080, path: "/x/srv")
        let incident = Incident(category: .security, severity: .watch, detectorID: "security.unexpectedListener", templateKey: "security.unexpectedListener", context: ["path": "/x/srv"], signature: "z", startedAt: Date())
        #expect(PortsReport.status(mine, listeners: [], incidents: [incident], allowed: []) == .review)
        #expect(PortsReport.status(mine, listeners: [item], incidents: [], allowed: [sig]) == .allowed)
        #expect(PortsReport.status(mine, listeners: [item], incidents: [], allowed: []) == .open)
        #expect(PortsReport.status(rows([port("rapportd", 51130, apple: true)])[0], listeners: [], incidents: [], allowed: []) == .macOS)
        #expect(PortsReport.Status.open.label == nil)
        let login = rows([port("launchd", 22, apple: true)])[0]
        #expect(login.status == .review)
        #expect(PortsReport.status(login, listeners: [], incidents: [], allowed: ["security:exposed:22"]) == .allowed)
    }

    @Test("Search by app or by port")
    func search() {
        let r = rows([port("node", 3000), port("postgres", 5432)])
        #expect(PortsReport.matching(r, "POST").map(\.name) == ["postgres"])
        #expect(PortsReport.matching(r, "300").map(\.name) == ["node"])
        #expect(PortsReport.matching(r, " ").count == 2)
    }

    @Test("A failed read is never an all-clear")
    @MainActor func failure() {
        #expect(PortsReport.subtitle(network: 0, read: false, failed: true) == "Not checked")
        #expect(PortsReport.subtitle(network: 0, read: true, failed: true) == "Not up to date")
        #expect(PortsReport.subtitle(network: 1, read: true, failed: false) == "1 app can be reached from your network")
        #expect(PortsReport.subtitle(network: 0, read: true, failed: false, complete: false) == "Not everything could be checked")
        #expect(PortsReport.subtitle(network: 2, read: true, failed: false, complete: false) == "At least 2 apps can be reached from your network")
        let m = OpenPortsModel()
        #expect(SharingState(m).summary == "Checking")
        m.show(PortReading(ports: [], complete: false)); #expect(SharingState(m).summary == "Not checked")
        m.show(PortReading(ports: [port("launchd", 445, apple: true)], complete: true)); #expect(SharingState(m).sentence.hasPrefix("File sharing is on."))
        m.show(nil); #expect(m.failed && m.ports.count == 1 && SharingState(m).summary == "Not checked")
        m.show(PortReading(ports: [], complete: true)); #expect(SharingState(m).summary == "Nothing shared")
    }
}
