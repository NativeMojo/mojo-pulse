import AppKit
import SwiftUI

/// What fills the disk, folder by folder.
struct DiskPage: View {
    let s: PulseServices
    @ObservedObject private var disk: DiskUsageModel
    @ObservedObject private var system: SystemCollector
    /// Folders opened from the map or the list, outermost first.
    @State private var opened: [DiskItem] = []

    init(s: PulseServices) { self.s = s; _disk = ObservedObject(wrappedValue: s.disk); _system = ObservedObject(wrappedValue: s.system) }

    private var free: Int64 { Int64(clamping: system.current.diskFreeBytes) }
    private var total: Int64 { Int64(clamping: system.current.diskTotalBytes) }

    var body: some View {
        PKPage(folder?.name ?? "Disk", folder.map(place) ?? (total > 0 ? "\(DiskText.size(free)) free of \(DiskText.size(total))" : "Pulse could not read how full the disk is"), back: back) {
            tools
        } content: {
            switch disk.phase {
            case .idle:
                PKEmpty("internaldrive", "See what fills your disk", "Pulse measures your Home and Applications folders. Nothing is read until you start, and it can take a few minutes.") {
                    Button("Scan now") { disk.scan(FileManager.default.homeDirectoryForCurrentUser) }.buttonStyle(.pkMain)
                }.fillsPKPage()
            case .scanning: scanning
            case .failed:
                PKEmpty("exclamationmark.triangle", "Pulse could not read that folder", "It may have been moved, or Pulse may not be allowed to open it.") {
                    Button("Try again") { disk.rescan() }.buttonStyle(.pk)
                }.fillsPKPage()
            case .done: if let root = disk.root { result(root) }
            }
        }
        .onChange(of: disk.root?.id) { opened = [] }
    }

    @ViewBuilder private var tools: some View {
        if disk.phase == .scanning { PKTool("Stop", "xmark") { disk.cancelScan() } } else {
            PKTool("Choose folder", "internaldrive") { choose() }
            if disk.phase == .done { PKTool("Scan again", "arrow.clockwise") { disk.rescan() } }
        }
    }

    /// The folder on screen, when one was opened.
    private var folder: DiskItem? { disk.phase == .done ? opened.last : nil }
    private func place(_ f: DiskItem) -> String {
        let atHome = f.url?.deletingLastPathComponent().path == FileManager.default.homeDirectoryForCurrentUser.path
        let parent = opened.dropLast().last?.name ?? (disk.scansHome ? (atHome ? "your home folder" : nil) : disk.root?.name)
        return DiskText.size(f.size) + (parent.map { ", inside \($0)" } ?? "")
    }
    private var back: PKBack? { folder == nil ? nil : PKBack(opened.dropLast().last?.name ?? "Disk") { opened.removeLast() } }

    private var scanning: some View {
        let used = total - free
        return PKEmpty("internaldrive", disk.scansHome ? "Scanning your disk" : "Scanning \(DiskText.short(disk.rootURL.lastPathComponent))",
                       "\(disk.items.formatted()) items so far, \(DiskText.size(disk.bytes)). You can keep using Pulse while it runs.", working: true) {
            // How big one chosen folder is can't be known ahead, so it gets no bar.
            if disk.scansHome, used > 0 {
                PKMeter(fraction: min(0.98, Double(disk.bytes) / Double(used)), warnAt: 2, color: PK.sel, height: 6).frame(width: 260).accessibilityLabel("Scanning")
            }
        }
        .fillsPKPage()
    }

    @ViewBuilder private func result(_ root: DiskNode) -> some View {
        let items = opened.last?.items ?? DiskItem.list(root.children, atHome: disk.scansHome), size = opened.last?.size ?? root.size
        let name = disk.scansHome || !opened.isEmpty ? "By folder" : root.name
        if total > 0 {
            VStack(alignment: .leading, spacing: 6) {
                PKMeter(fraction: Double(total - free) / Double(total), warnAt: 0.9, color: PK.down, height: 12).accessibilityLabel("Disk used")
                Text("\(DiskText.size(total - free)) used. Identical copies are counted once.").font(.system(size: 12)).foregroundStyle(PK.ink2)
            }
        }
        PKSection(name, note: items.isEmpty ? "" : DiskText.size(size)) {
            if items.isEmpty { PKCard { Text("Nothing here that Pulse can read.").font(.system(size: 12.5)).foregroundStyle(PK.ink2).padding(14) } } else { DiskMap(items: DiskItem.tiles(items)) { open($0) } }
        }
        if !items.isEmpty {
            let top = Array(items.prefix(8))
            PKSection(top.allSatisfy(\.isFolder) ? "Largest folders" : "Largest items") {
                PKCard {
                    ForEach(top) { item in
                        Button { open(item) } label: {
                            PKRow(item.name, last: item.id == top.last?.id) {
                                Text(DiskText.size(item.size))
                                PKIcon(item.items.isEmpty ? "arrow.up.forward" : "chevron.right", size: 10).foregroundStyle(PK.ink3)
                            }
                        }
                        .buttonStyle(PKRowButtonStyle()).help(item.url.map { DiskText.place($0) } ?? item.name)
                        .accessibilityHint(item.items.isEmpty ? "Shows it in Finder" : "Opens it here")
                    }
                }
            }
        }
    }

    /// Folders open here; a single file, or a folder too small to map, shows in Finder.
    private func open(_ item: DiskItem) {
        if !item.items.isEmpty { opened.append(item) } else if let url = item.url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        panel.prompt = "Scan"; panel.directoryURL = disk.rootURL
        let model = disk
        panel.begin { answer in
            MainActor.assumeIsolated { if answer == .OK, let url = panel.url { model.scan(url) } }
        }
    }
}

/// One block of the map: a folder, a file, or several small things together.
struct DiskItem: Identifiable {
    let id: String, name: String, size: Int64, url: URL?, isFolder: Bool
    private let nodes: [DiskNode], group: [DiskItem]
    var isRest = false
    /// What is inside, largest first. Worked out only when asked for.
    var items: [DiskItem] { group.isEmpty ? Self.list(nodes, atHome: false) : group }

    init(_ n: DiskNode, name: String? = nil) {
        id = "\(n.url.path)|\(n.name)"; self.name = name ?? n.name; size = n.size; url = n.url; isFolder = n.isDirectory; nodes = n.children; group = []
    }
    init(_ name: String, group: [DiskItem], isRest: Bool = false) {
        id = "group|\(name)|\(group.first?.id ?? "")"; self.name = name; size = group.reduce(0) { $0 + $1.size }; url = nil; isFolder = true; nodes = []; self.group = group; self.isRest = isRest
    }

    /// The folders and files of one level, largest first. In the Home folder the
    /// dot-named ones, where developer tools keep their files, count as one.
    static func list(_ nodes: [DiskNode], atHome: Bool) -> [DiskItem] {
        let real = nodes.filter { $0.size > 0 }
        guard atHome else { return real.map { DiskItem($0) }.sorted { $0.size > $1.size } }
        var out: [DiskItem] = [], hidden: [DiskItem] = []
        let shared = real.contains { $0.url.path == "/Applications" }
        for n in real {
            if n.name == ".Trash" { out.append(DiskItem(n, name: "Trash")) }
            else if n.name.hasPrefix(".") { hidden.append(DiskItem(n)) }
            else if shared, n.name == "Applications", n.url.path != "/Applications" { out.append(DiskItem(n, name: "Applications in Home")) }
            else { out.append(DiskItem(n)) }
        }
        if !hidden.isEmpty { out.append(DiskItem("Hidden tool folders", group: hidden.sorted { $0.size > $1.size })) }
        return out.sorted { $0.size > $1.size }
    }

    /// At most six blocks: the largest five, and the rest as one.
    static func tiles(_ items: [DiskItem]) -> [DiskItem] {
        guard items.count > 6 else { return items }
        return (items.prefix(5) + [DiskItem("Everything else", group: Array(items.dropFirst(5)), isRest: true)]).sorted { $0.size > $1.size }
    }
}

/// Up to six blocks in three columns, each as large as its share.
struct DiskMap: View {
    let items: [DiskItem], open: (DiskItem) -> Void
    init(items: [DiskItem], open: @escaping (DiskItem) -> Void) { self.items = items; self.open = open }
    private static let colors: [UInt32] = [0x7fb2f5, 0xefb27a, 0x5fd3bd, 0xb79bee, 0xee9dbb, 0x8fd0e8]

    var body: some View {
        GeometryReader { g in
            let rects = Self.layout(items.map { Double($0.size) }, in: g.size)
            ForEach(Array(zip(items.indices, rects)), id: \.0) { i, r in
                block(items[i], color: PK.hex(items[i].isRest ? 0x93a6ba : Self.colors[items[..<i].filter { !$0.isRest }.count % Self.colors.count]), size: r.size)
                    .frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
            }
        }
        .frame(height: 290)
    }

    private func block(_ item: DiskItem, color: Color, size: CGSize) -> some View {
        let low = size.height < 54, name = Text(item.name).fontWeight(.bold), bytes = Text(DiskText.size(item.size)).font(.system(size: 12))
        return Button { open(item) } label: {
            RoundedRectangle(cornerRadius: min(8, size.height / 3, size.width / 3), style: .continuous).fill(color)
                .overlay(alignment: low ? .leading : .topLeading) {
                    if size.width >= 64, size.height >= 22 {
                        Group { if low { HStack(alignment: .firstTextBaseline, spacing: 8) { name; bytes } } else { VStack(alignment: .leading, spacing: 1) { name; bytes } } }
                            .foregroundStyle(PK.hex(0x10141c)).lineLimit(1).padding(.horizontal, 12).padding(.vertical, low ? 0 : 10)
                    }
                }
                .clipped().contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("\(item.name), \(DiskText.size(item.size))").accessibilityLabel("\(item.name), \(DiskText.size(item.size))")
    }

    /// The largest gets the first column; the others fill the next two in turn.
    nonisolated static func layout(_ sizes: [Double], in area: CGSize, gap: CGFloat = 4) -> [CGRect] {
        let columns = [[0], [1, 3], [2, 4, 5]].map { $0.filter { $0 < sizes.count } }.filter { !$0.isEmpty }
        let total = sizes.prefix(6).reduce(0, +)
        guard total > 0, area.width > 0 else { return sizes.map { _ in .zero } }
        var out = [CGRect](repeating: .zero, count: sizes.count), x: CGFloat = 0
        let width = max(0, area.width - gap * CGFloat(columns.count - 1))
        for column in columns {
            let sum = column.reduce(0) { $0 + sizes[$1] }, w = width * sum / total, height = max(0, area.height - gap * CGFloat(column.count - 1))
            var y: CGFloat = 0
            for i in column { let h = sum > 0 ? height * sizes[i] / sum : 0; out[i] = CGRect(x: x, y: y, width: w, height: h); y += h + gap }
            x += w + gap
        }
        return out
    }
}

enum DiskText {
    /// Finder's units: "616 GB", "1.38 TB", "2 TB".
    static func size(_ bytes: Int64) -> String {
        var v = Double(max(0, bytes)) / 1000, unit = 0
        let units = ["KB", "MB", "GB", "TB", "PB"]
        while v >= 999.5, unit < units.count - 1 { v /= 1000; unit += 1 }
        let digits = unit >= 3 ? 2 : v < 10 && unit == 2 ? 1 : 0
        var s = String(format: "%.\(digits)f", v)
        if s.contains(".") { while s.hasSuffix("0") { s.removeLast() }; if s.hasSuffix(".") { s.removeLast() } }
        return "\(s) \(units[unit])"
    }

    static func place(_ url: URL) -> String { (url.path as NSString).abbreviatingWithTildeInPath }

    /// Short enough for a button.
    static func short(_ name: String, _ limit: Int = 22) -> String { name.count <= limit ? name : name.prefix(limit / 2) + "…" + name.suffix(limit / 2 - 1) }
}
