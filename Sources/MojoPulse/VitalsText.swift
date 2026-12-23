import Foundation

/// Disk space in the units Finder and System Settings use (1 GB = 1000³), so
/// the popover, Disk Usage and alerts all agree with them. Memory stays in
/// binary units, as Activity Monitor shows it.
enum StorageSize {
    static let gigabyte = 1_000_000_000.0

    /// Value and unit: ("616", "GB"), ("2.0", "TB").
    static func parts(_ bytes: UInt64) -> (String, String) {
        let gb = Double(bytes) / gigabyte
        if gb >= 1000 { return (String(format: "%.1f", gb / 1000), "TB") }
        if gb >= 1 { return (String(format: "%.0f", gb), "GB") }
        return (String(format: "%.0f", Double(bytes) / 1_000_000), "MB")
    }
}

/// The CPU row's one-line answer.
enum CPURowAnswer {
    /// Whole-Mac percentages, 0–100. The CPU line matches where the process
    /// sampler starts watching closely, so a culprit is known by then.
    static let cpuBusy = 50.0
    static let gpuBusy = 60.0

    static func text(cpuPercent: Double, gpuPercent: Double?, processes: ProcessSnapshot) -> String {
        if cpuPercent >= cpuBusy {
            // Both sides of this are in "percent of one core", unlike the
            // whole-Mac figure above.
            if let top = processes.topGroupsByCPU.first, processes.totalCPUPercent > 0,
               top.cpuPercent > processes.totalCPUPercent / 2 {
                return "\(top.name) is most of it"
            }
            return "working hard"
        }
        guard let gpuPercent else { return "quiet" }
        return gpuPercent >= gpuBusy ? "GPU busy" : "both quiet"
    }
}
