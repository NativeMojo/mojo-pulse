import Foundation
import Testing
@testable import MojoPulse

@Suite struct CPUPercentTests {
    typealias Ticks = SystemCollector.CPUTicks

    @Test func shareOfTicksThatWereNotIdle() {
        let a = Ticks(user: 100, system: 100, idle: 100, nice: 0)
        let b = Ticks(user: 120, system: 110, idle: 160, nice: 10)
        #expect(SystemCollector.cpuPercent(from: a, to: b) == 40)
    }

    @Test("Counters that haven't moved are no reading, not 0%")
    func unchangedCounters() {
        let a = Ticks(user: 1, system: 2, idle: 3, nice: 4)
        #expect(SystemCollector.cpuPercent(from: a, to: a) == nil)
    }

    @Test func survivesTheCountersWrapping() {
        let a = Ticks(user: .max - 9, system: 0, idle: .max - 4, nice: 0)
        let b = Ticks(user: 20, system: 0, idle: 5, nice: 0)
        #expect(SystemCollector.cpuPercent(from: a, to: b) == 75)
    }

    /// The reported bug: a forced tick right after a regular one charted as 0%.
    @Test @MainActor func samplesTakenTooCloseRepeatTheLastReading() async throws {
        let collector = SystemCollector()
        collector.start()
        defer { collector.stop() }
        #expect(!collector.hasRates)
        try await Task.sleep(for: .milliseconds(1100))
        collector.sample()
        let measured = collector.current.cpuPercent
        #expect(collector.hasRates)
        collector.sample()
        #expect(collector.current.cpuPercent == measured)
    }
}

@Suite struct MemoryAndUnitsTests {
    @Test func memoryUsedIsAppWiredAndCompressed() {
        #expect(SystemCollector.memoryUsedPages(anonymous: 100, purgeable: 10, wired: 20, compressor: 30) == 140)
        #expect(SystemCollector.memoryUsedPages(anonymous: 5, purgeable: 10, wired: 20, compressor: 30) == 50)
    }

    @Test("Traffic through a tunnel is counted once, on the interface that carries it")
    func interfaces() {
        for name in ["en0", "en12", "awdl0", "pdp_ip0"] {
            #expect(SystemCollector.countsTowardThroughput(interface: name))
        }
        for name in ["lo0", "utun4", "ipsec0", "ppp0", "bridge100", "vmenet0", "vlan1", "gif0"] {
            #expect(!SystemCollector.countsTowardThroughput(interface: name))
        }
    }

    @Test("Disk space reads the way Finder shows it")
    func storage() {
        #expect(StorageSize.parts(616_000_000_000) == ("616", "GB"))
        #expect(StorageSize.parts(1_995_000_000_000) == ("2.0", "TB"))
        #expect(StorageSize.parts(250_000_000) == ("250", "MB"))
    }
}

@Suite struct CPURowAnswerTests {
    private func processes(top: Double, total: Double) -> ProcessSnapshot {
        let root = ProcInfo(pid: 1, name: "Builder", path: "/x", cpuPercent: top, memoryBytes: 0)
        var s = ProcessSnapshot.empty
        s.topGroupsByCPU = [ProcGroup(root: root, cpuPercent: top, memoryBytes: 0, count: 1)]
        s.totalCPUPercent = total
        return s
    }

    @Test func aPeggedMacIsNotQuiet() {
        #expect(CPURowAnswer.text(cpuPercent: 100, gpuPercent: 0, processes: .empty) == "working hard")
        #expect(CPURowAnswer.text(cpuPercent: 10, gpuPercent: 0, processes: .empty) == "quiet")
        #expect(CPURowAnswer.text(cpuPercent: 10, gpuPercent: nil, processes: .empty) == "quiet")
        #expect(CPURowAnswer.text(cpuPercent: 10, gpuPercent: 80, processes: .empty) == "GPU busy")
    }

    @Test("Nearly half the Mac in use is not quiet")
    func theMiddle() {
        #expect(CPURowAnswer.text(cpuPercent: 47, gpuPercent: 10, processes: .empty) == "fairly busy")
        #expect(CPURowAnswer.text(cpuPercent: 47, gpuPercent: 10, processes: processes(top: 500, total: 800)) == "mostly Builder")
        #expect(CPURowAnswer.text(cpuPercent: 25, gpuPercent: 0, processes: processes(top: 100, total: 800)) == "fairly busy")
        #expect(CPURowAnswer.text(cpuPercent: 24, gpuPercent: 0, processes: processes(top: 500, total: 800)) == "quiet")
        #expect(CPURowAnswer.text(cpuPercent: 30, gpuPercent: 80, processes: .empty) == "GPU busy")
        #expect(CPURowAnswer.text(cpuPercent: 60, gpuPercent: 80, processes: .empty) == "working hard")
    }

    @Test("One process is named only when it's really most of the load")
    func attribution() {
        #expect(CPURowAnswer.text(cpuPercent: 90, gpuPercent: 0, processes: processes(top: 900, total: 1500))
                == "mostly Builder")
        #expect(CPURowAnswer.text(cpuPercent: 90, gpuPercent: 0, processes: processes(top: 100, total: 1500))
                == "working hard")
    }
}
