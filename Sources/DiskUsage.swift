import SwiftUI
import AppKit

// MARK: - Folder sizes in Details

/// Recursive folder sizes for the Size column, computed two at a time off the
/// main thread and remembered for five minutes. Network volumes are skipped:
/// walking a NAS tree to fill a column would keep it awake and the pane busy.
final class FolderSizes: ObservableObject, @unchecked Sendable {
    static let shared = FolderSizes()
    static let changed = Notification.Name("FolderSizesChanged")

    @Published private(set) var version = 0
    private let lock = NSLock()
    private var cache: [String: (bytes: Int64, at: Date)] = [:]
    private var pending: Set<String> = []
    private var bumpScheduled = false
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 2
        q.qualityOfService = .utility
        return q
    }()

    /// Known size, or nil (and a computation queued) when it is not known yet.
    func bytes(_ url: URL, request: Bool = true) -> Int64? {
        let key = url.path
        lock.lock()
        let hit = cache[key].flatMap { Date().timeIntervalSince($0.at) < 300 ? $0.bytes : nil }
        let queue = hit == nil && request && !pending.contains(key)
        if queue { pending.insert(key) }
        lock.unlock()
        if queue {
            if Loader.isRemote(url) { return nil }
            self.queue.addOperation { [weak self] in
                let size = Ops.folderSize(url).bytes
                self?.store(key, size)
            }
        }
        return hit
    }

    func text(_ item: FileItem) -> String {
        if Loader.isRemote(item.url) { return "" }
        return bytes(item.url).map(FileItem.kbText) ?? "…"
    }

    func clear() {
        lock.lock(); cache.removeAll(); lock.unlock()
    }

    private func store(_ key: String, _ size: Int64) {
        lock.lock()
        cache[key] = (size, Date())
        pending.remove(key)
        let schedule = !bumpScheduled
        bumpScheduled = true
        lock.unlock()
        // One redraw (and one resort) per burst, not one per folder.
        guard schedule else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            self.lock.lock(); self.bumpScheduled = false; self.lock.unlock()
            self.version += 1
            NotificationCenter.default.post(name: FolderSizes.changed, object: nil)
        }
    }
}

// MARK: - Flat view

extension Loader {
    /// Every file below `root`, folders flattened away (Directory Opus' "Flat view").
    static func flatContents(of root: URL, showHidden: Bool, limit: Int = 50_000) -> [FileItem] {
        var opts: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
        if !showHidden { opts.insert(.skipsHiddenFiles) }
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                     options: opts, errorHandler: { _, _ in true })
        else { return [] }
        var out: [FileItem] = []
        while let u = e.nextObject() as? URL, out.count < limit {
            guard let item = item(at: u), !item.isDirectory || item.isPackage else { continue }
            out.append(item)
        }
        return out
    }
}

extension Explorer {
    var isFlat: Bool {
        guard let root = tab.flatRoot, case .folder(let u) = tab.location else { return false }
        return root == u
    }

    func toggleFlat() {
        guard case .folder(let u) = tab.location else { NSSound.beep(); return }
        tab.flatRoot = isFlat ? nil : u
        tab.selection = []
        reload()
    }

    /// The sub-folder a flat-view row lives in, relative to the flattened folder.
    func flatSubfolder(_ item: FileItem) -> String? {
        guard isFlat, let root = tab.flatRoot else { return nil }
        // The enumerator may report resolved paths (/Volumes/… for a symlinked
        // ~/Programmi): fall back to comparing both sides resolved.
        for (dir, top) in [(item.url.deletingLastPathComponent().path, root.path),
                           (item.url.deletingLastPathComponent().resolvingSymlinksInPath().path,
                            root.resolvingSymlinksInPath().path)] {
            let base = top.hasSuffix("/") ? top : top + "/"
            if dir.hasPrefix(base) { return String(dir.dropFirst(base.count)) }
            if dir == top { return "" }
        }
        return nil
    }
}

// MARK: - Disk usage

final class DUNode: Identifiable {
    let id = UUID()
    let url: URL
    let name: String
    let isDirectory: Bool
    var size: Int64 = 0
    var files = 0
    var children: [DUNode] = []
    weak var parent: DUNode?

    init(url: URL, name: String, isDirectory: Bool, size: Int64 = 0) {
        self.url = url; self.name = name; self.isDirectory = isDirectory; self.size = size
    }
}

enum DiskScanner {
    static let keepFiles = 40

    /// Allocated sizes of the whole tree, hidden files included, without
    /// crossing into other volumes. Each folder keeps its largest files and
    /// folds the rest into one "smaller files" entry, so a home folder with
    /// millions of files stays a few megabytes of tree.
    static func scan(_ root: URL, token: CancelToken, progress: @escaping (Int) -> Void) -> DUNode {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey,
                                      .fileAllocatedSizeKey, .fileSizeKey, .volumeIdentifierKey]
        let fm = FileManager.default
        let rootVolume = (try? root.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
        var seen = 0
        let node = DUNode(url: root, name: root.lastPathComponent.isEmpty ? root.path : root.lastPathComponent,
                          isDirectory: true)

        func walk(_ dir: DUNode) {
            if token.cancelled { return }
            let children = (try? fm.contentsOfDirectory(at: dir.url, includingPropertiesForKeys: keys, options: [])) ?? []
            var files: [DUNode] = []
            for child in children {
                if token.cancelled { return }
                guard let v = try? child.resourceValues(forKeys: Set(keys)) else { continue }
                seen += 1
                if seen % 2000 == 0 { progress(seen) }
                if v.isDirectory == true && v.isSymbolicLink != true {
                    if let rv = rootVolume, let cv = v.volumeIdentifier as? NSObject, !rv.isEqual(cv) { continue }
                    let sub = DUNode(url: child, name: child.lastPathComponent, isDirectory: true)
                    sub.parent = dir
                    walk(sub)
                    dir.size += sub.size; dir.files += sub.files
                    dir.children.append(sub)
                } else {
                    let size = Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? v.fileSize ?? 0)
                    dir.size += size; dir.files += 1
                    files.append(DUNode(url: child, name: child.lastPathComponent, isDirectory: false, size: size))
                }
            }
            files.sort { $0.size > $1.size }
            if files.count > keepFiles {
                let rest = files[keepFiles...]
                let other = DUNode(url: dir.url, name: trp(rest.count, "%@ smaller file", "%@ smaller files"),
                                   isDirectory: false, size: rest.reduce(0) { $0 + $1.size })
                files = Array(files.prefix(keepFiles)) + [other]
            }
            files.forEach { $0.parent = dir }
            dir.children += files
            dir.children.sort { $0.size > $1.size }
        }

        walk(node)
        return node
    }

    /// Squarified treemap (Bruls, Huizing, van Wijk): one rect per value, in
    /// order, together tiling `rect` with areas proportional to the values.
    static func squarify(_ values: [Double], in r: CGRect) -> [CGRect] {
        let total = values.reduce(0, +)
        guard total > 0, r.width > 0, r.height > 0 else { return values.map { _ in .zero } }
        let scale = Double(r.width * r.height) / total
        let areas = values.map { $0 * scale }
        var rect = r, out: [CGRect] = [], i = 0
        while i < areas.count {
            let side = Double(min(rect.width, rect.height))
            func worst(_ row: ArraySlice<Double>) -> Double {
                let s = row.reduce(0, +), mx = row.max() ?? 0, mn = row.min() ?? 0
                guard s > 0, mn > 0 else { return .infinity }
                return max(side * side * mx / (s * s), (s * s) / (side * side * mn))
            }
            var j = i + 1
            while j < areas.count && worst(areas[i...j]) <= worst(areas[i..<j]) { j += 1 }
            let row = areas[i..<j], s = row.reduce(0, +)
            if rect.width >= rect.height {
                let w = CGFloat(s / Double(rect.height)); var y = rect.minY
                for a in row {
                    let h = w > 0 ? CGFloat(a) / w : 0
                    out.append(CGRect(x: rect.minX, y: y, width: w, height: h)); y += h
                }
                rect = CGRect(x: rect.minX + w, y: rect.minY, width: max(0, rect.width - w), height: rect.height)
            } else {
                let h = CGFloat(s / Double(rect.width)); var x = rect.minX
                for a in row {
                    let w = h > 0 ? CGFloat(a) / h : 0
                    out.append(CGRect(x: x, y: rect.minY, width: w, height: h)); x += w
                }
                rect = CGRect(x: rect.minX, y: rect.minY + h, width: rect.width, height: max(0, rect.height - h))
            }
            i = j
        }
        return out
    }
}

struct DiskUsageDialog: View {
    @ObservedObject var ex: Explorer
    let start: URL?
    var maxHeight: CGFloat = 340
    let onClose: () -> Void

    @State private var root: URL?
    @State private var tree: DUNode?
    @State private var current: DUNode?
    @State private var hovered: UUID?
    @State private var scanning = false
    @State private var progress = 0
    @State private var token = CancelToken()

    private var mapHeight: CGFloat { max(180, min(340, maxHeight - 150)) }

    var body: some View {
        WinDialog(title: tr("Disk usage"), width: 860, onClose: close) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(spacing: 10) {
                    FolderPickerRow(title: tr("Folder"), url: $root)
                    HStack(spacing: 10) {
                        WinDialogButton(title: scanning ? tr("Analysing…") : tr("Analyse"), primary: true,
                                        enabled: root != nil && !scanning) { scan() }
                        WinDialogButton(title: tr("Up one level"), enabled: current?.parent != nil) {
                            current = current?.parent
                        }
                        Text(header)
                            .font(Win.body(11)).foregroundStyle(Win.textSecondary)
                            .lineLimit(1).truncationMode(.head)
                        Spacer(minLength: 0)
                    }
                }
                .padding(16)
                Divider().overlay(Win.divider)
                if let current {
                    HStack(alignment: .top, spacing: 12) {
                        treemap(current).frame(width: 470, height: mapHeight)
                        list(current).frame(height: mapHeight)
                    }
                    .padding(12)
                } else {
                    Text(scanning ? trp(progress, "%@ item scanned", "%@ items scanned")
                                  : tr("Pick a folder or drive and analyse what takes up its space."))
                        .font(Win.body(12)).foregroundStyle(Win.textTertiary)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                }
            }
        } footer: {
            WinDialogButton(title: tr("Open in this window"), enabled: current != nil) {
                if let u = current?.url { close(); ex.go(to: u) }
            }
            WinDialogButton(title: tr("Close"), primary: true, action: close)
        }
        .onAppear {
            root = start ?? ex.currentDirectory
            if root != nil { scan() }
        }
    }

    private var header: String {
        guard let current else { return "" }
        return "\(current.url.path) · \(FileItem.friendlySize(current.size)) · "
            + trp(current.files, "%@ file", "%@ files")
    }

    private func colour(_ n: DUNode) -> Color {
        if n.isDirectory { return Win.accent }
        let ext = n.url.pathExtension.lowercased()
        guard !ext.isEmpty, n.url != n.parent?.url else { return Color.gray }
        let hue = Double(ext.unicodeScalars.reduce(UInt32(7)) { ($0 &* 31) &+ $1.value } % 360) / 360
        return Color(hue: hue, saturation: 0.45, brightness: 0.7)
    }

    private func treemap(_ node: DUNode) -> some View {
        let shown = Array(node.children.filter { $0.size > 0 }.prefix(120))
        let rects = DiskScanner.squarify(shown.map { Double($0.size) },
                                         in: CGRect(x: 0, y: 0, width: 470, height: mapHeight))
        return ZStack(alignment: .topLeading) {
            WinRR(radius: 4).fill(Win.field)
            ForEach(Array(zip(shown, rects)), id: \.0.id) { n, r in
                let lit = hovered == n.id
                Rectangle()
                    .fill(colour(n).opacity(n.isDirectory ? (lit ? 0.95 : 0.7) : (lit ? 0.9 : 0.6)))
                    .overlay(Rectangle().stroke(Win.dialog, lineWidth: 1))
                    .overlay(alignment: .topLeading) {
                        if r.width > 60 && r.height > 28 {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(n.name).font(Win.body(11, weight: .semibold)).lineLimit(1)
                                Text(FileItem.friendlySize(n.size)).font(Win.body(10))
                            }
                            .foregroundStyle(.white)
                            .padding(4)
                        }
                    }
                    .frame(width: max(0, r.width), height: max(0, r.height))
                    .offset(x: r.minX, y: r.minY)
                    .onHover { hovered = $0 ? n.id : (hovered == n.id ? nil : hovered) }
                    .onTapGesture { drill(n) }
                    .help("\(n.name) — \(FileItem.friendlySize(n.size))")
            }
        }
        .clipShape(WinRR(radius: 4))
    }

    private func list(_ node: DUNode) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(node.children.prefix(300)) { n in
                    let share = node.size > 0 ? Double(n.size) / Double(node.size) : 0
                    HStack(spacing: 8) {
                        Glyph(icon: n.isDirectory ? .folderOutline : .document, size: 13,
                              color: n.isDirectory ? Win.accent : Win.textSecondary, weight: 1.15)
                        Text(n.name).font(Win.body(12)).foregroundStyle(Win.text)
                            .lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 6)
                        ZStack(alignment: .leading) {
                            Capsule().fill(Win.field)
                            Capsule().fill(colour(n)).frame(width: max(2, 60 * share))
                        }
                        .frame(width: 60, height: 5)
                        Text(String(format: "%.1f%%", share * 100))
                            .font(Win.body(11)).foregroundStyle(Win.textTertiary)
                            .frame(width: 44, alignment: .trailing)
                        Text(FileItem.friendlySize(n.size))
                            .font(Win.body(11)).foregroundStyle(Win.textSecondary)
                            .frame(width: 70, alignment: .trailing)
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(WinRR(radius: 3).fill(hovered == n.id ? Win.subtleHover : .clear))
                    .contentShape(Rectangle())
                    .onHover { hovered = $0 ? n.id : (hovered == n.id ? nil : hovered) }
                    .onTapGesture { drill(n) }
                }
            }
        }
    }

    private func drill(_ n: DUNode) {
        if n.isDirectory && !n.children.isEmpty { current = n; hovered = nil }
    }

    private func scan() {
        guard let root else { return }
        token.cancelled = true
        let t = CancelToken(); token = t
        scanning = true; tree = nil; current = nil; progress = 0
        DispatchQueue.global(qos: .userInitiated).async {
            let node = DiskScanner.scan(root, token: t) { n in DispatchQueue.main.async { progress = n } }
            DispatchQueue.main.async {
                guard !t.cancelled else { return }
                tree = node; current = node; scanning = false
            }
        }
    }

    private func close() { token.cancelled = true; onClose() }
}
