import SwiftUI
import AppKit
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

// MARK: - Select by pattern

enum Wildcard {
    /// `*.jpg; *.png` style masks, case-insensitive, `;` or `,` separated.
    /// A mask without `*`, `?` or `[` matches as a substring, like Explorer's search box.
    static func masks(_ raw: String) -> [String] {
        raw.split(whereSeparator: { $0 == ";" || $0 == "," })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { $0.contains(where: { "*?[".contains($0) }) ? $0 : "*\($0)*" }
    }

    static func matches(_ name: String, _ masks: [String]) -> Bool {
        masks.contains { fnmatch($0, name, FNM_CASEFOLD) == 0 }
    }
}

extension Explorer {
    /// Adds (or removes) the items whose name matches; returns how many matched.
    @discardableResult
    func selectMatching(_ pattern: String, deselect: Bool) -> Int {
        let masks = Wildcard.masks(pattern)
        let hits = Set(tab.items.filter { Wildcard.matches($0.name, masks) }.map(\.id))
        if deselect { tab.selection.subtract(hits) } else { tab.selection.formUnion(hits) }
        return hits.count
    }

    /// Records files a tool created next to the originals, so Undo removes them.
    func recordCreated(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        undoStack.append(.copy(created: urls))
        redoStack.removeAll()
    }
}

struct SelectPatternDialog: View {
    @ObservedObject var ex: Explorer
    let onClose: () -> Void
    @AppStorage("selectPattern") private var pattern = "*.jpg; *.png"

    var body: some View {
        WinDialog(title: tr("Select by pattern"), width: 420, onClose: onClose) {
            VStack(alignment: .leading, spacing: 10) {
                Text(tr("Wildcards * and ?, several masks separated by ;"))
                    .font(Win.body(11)).foregroundStyle(Win.textTertiary)
                TextField("", text: $pattern)
                    .textFieldStyle(.plain)
                    .font(Win.body(12)).foregroundStyle(Win.text)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(WinRR(radius: 4).fill(Win.field))
                    .overlay(WinRR(radius: 4).stroke(Win.stroke, lineWidth: 1))
                    .onSubmit { run(deselect: false) }
                Text(trp(count, "%@ item matches", "%@ items match"))
                    .font(Win.body(11)).foregroundStyle(Win.textSecondary)
            }
            .padding(16)
        } footer: {
            WinDialogButton(title: tr("Select"), primary: true, enabled: count > 0) { run(deselect: false) }
            WinDialogButton(title: tr("Deselect"), enabled: count > 0) { run(deselect: true) }
            WinDialogButton(title: tr("Cancel"), action: onClose)
        }
    }

    private var count: Int {
        let masks = Wildcard.masks(pattern)
        return masks.isEmpty ? 0 : ex.tab.items.filter { Wildcard.matches($0.name, masks) }.count
    }

    private func run(deselect: Bool) {
        guard count > 0 else { NSSound.beep(); return }
        ex.selectMatching(pattern, deselect: deselect)
        onClose()
    }
}

// MARK: - Checksums

enum Checksums {
    /// MD5, SHA-1 and SHA-256 in one streaming pass, so a large file is read once.
    static func compute(_ url: URL, cancelled: () -> Bool = { false }) -> [(name: String, hex: String)]? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var md5 = Insecure.MD5(), sha1 = Insecure.SHA1(), sha256 = SHA256()
        while true {
            if cancelled() { return nil }
            let chunk: Data? = autoreleasepool { try? handle.read(upToCount: 1 << 20) }
            guard let chunk, !chunk.isEmpty else { break }
            md5.update(data: chunk); sha1.update(data: chunk); sha256.update(data: chunk)
        }
        func hex<D: Sequence>(_ d: D) -> String where D.Element == UInt8 { d.map { String(format: "%02x", $0) }.joined() }
        return [("MD5", hex(md5.finalize())), ("SHA-1", hex(sha1.finalize())), ("SHA-256", hex(sha256.finalize()))]
    }
}

struct ChecksumsView: View {
    let url: URL
    @State private var sums: [(name: String, hex: String)]?
    @State private var failed = false
    @State private var expected = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let sums {
                ForEach(sums, id: \.name) { s in
                    HStack(alignment: .top, spacing: 8) {
                        DialogRow(s.name + ":", s.hex)
                        WinButton(padding: 6, height: 22) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(s.hex, forType: .string)
                        } content: {
                            Glyph(icon: .copy, size: 12, color: Win.textSecondary, weight: 1.15)
                        }
                        .help(tr("Copy"))
                    }
                }
                Divider().overlay(Win.divider).padding(.vertical, 8)
                LabelledField(label: tr("Compare with"), text: $expected, width: 384)
                if let verdict {
                    Text(verdict ? tr("Match: %@", verdictName) : tr("No match"))
                        .font(Win.body(12, weight: .semibold))
                        .foregroundStyle(verdict ? Win.accent : Win.danger)
                        .padding(.top, 6)
                }
            } else {
                Text(failed ? tr("Could not read the file.") : tr("Calculating…"))
                    .font(Win.body(12)).foregroundStyle(Win.textSecondary)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .onAppear(perform: start)
    }

    private var cleaned: String { expected.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    private var verdictName: String { sums?.first { $0.hex == cleaned }?.name ?? "" }
    private var verdict: Bool? {
        guard let sums, !cleaned.isEmpty else { return nil }
        return sums.contains { $0.hex == cleaned }
    }

    private func start() {
        guard sums == nil else { return }
        let url = url
        DispatchQueue.global(qos: .userInitiated).async {
            let r = Checksums.compute(url)
            DispatchQueue.main.async { if let r { sums = r } else { failed = true } }
        }
    }
}

// MARK: - Duplicate finder

struct DuplicateFile: Identifiable, Hashable {
    var id: String { url.path }
    let url: URL
    let size: Int64
    let modified: Date
}

final class CancelToken: @unchecked Sendable { var cancelled = false }

enum DuplicateFinder {
    /// Groups of identical files under `root`: same size, then same SHA-256 of
    /// the first 64 KiB, then same full SHA-256. Largest waste first.
    static func scan(_ root: URL, token: CancelToken, progress: @escaping (Int) -> Void) -> [[DuplicateFile]] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey, .isSymbolicLinkKey]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                          options: [.skipsHiddenFiles, .skipsPackageDescendants])
        else { return [] }
        var bySize: [Int64: [DuplicateFile]] = [:]
        var seen = 0
        for case let url as URL in walker {
            if token.cancelled { return [] }
            guard let v = try? url.resourceValues(forKeys: Set(keys)),
                  v.isRegularFile == true, v.isSymbolicLink != true,
                  let size = v.fileSize, size > 0 else { continue }
            bySize[Int64(size), default: []].append(
                DuplicateFile(url: url, size: Int64(size), modified: v.contentModificationDate ?? .distantPast))
            seen += 1
            if seen % 500 == 0 { progress(seen) }
            if seen >= 500_000 { break }
        }
        var groups: [[DuplicateFile]] = []
        for (_, same) in bySize where same.count > 1 {
            for head in split(same, by: { digest($0, limit: 65_536) }) {
                let full = head.first!.size <= 65_536 ? [head] : split(head, by: { digest($0, limit: nil) })
                groups += full
                if token.cancelled { return [] }
            }
        }
        return groups
            .map { $0.sorted { $0.modified < $1.modified } }
            .sorted { $0[0].size * Int64($0.count - 1) > $1[0].size * Int64($1.count - 1) }
    }

    private static func split(_ files: [DuplicateFile], by key: (DuplicateFile) -> String?) -> [[DuplicateFile]] {
        var buckets: [String: [DuplicateFile]] = [:]
        for f in files { if let k = key(f) { buckets[k, default: []].append(f) } }
        return buckets.values.filter { $0.count > 1 }
    }

    static func digest(_ f: DuplicateFile, limit: Int?) -> String? {
        guard let h = try? FileHandle(forReadingFrom: f.url) else { return nil }
        defer { try? h.close() }
        var sha = SHA256()
        var remaining = limit ?? Int.max
        while remaining > 0 {
            let chunk: Data? = autoreleasepool { try? h.read(upToCount: min(1 << 20, remaining)) }
            guard let chunk, !chunk.isEmpty else { break }
            sha.update(data: chunk)
            remaining -= chunk.count
        }
        return sha.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

struct DuplicatesDialog: View {
    @ObservedObject var ex: Explorer
    var maxHeight: CGFloat = 340
    let onClose: () -> Void

    @State private var root: URL?
    @State private var groups: [[DuplicateFile]] = []
    @State private var marked: Set<String> = []
    @State private var scanning = false
    @State private var scanned = false
    @State private var progress = 0
    @State private var token = CancelToken()

    private var wasted: Int64 { groups.reduce(0) { $0 + $1[0].size * Int64($1.count - 1) } }
    private var markedBytes: Int64 { groups.joined().filter { marked.contains($0.id) }.reduce(0) { $0 + $1.size } }

    var body: some View {
        WinDialog(title: tr("Find duplicate files"), width: 680, onClose: close) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(spacing: 10) {
                    FolderPickerRow(title: tr("Folder"), url: $root)
                    HStack(spacing: 12) {
                        WinDialogButton(title: scanning ? tr("Searching…") : tr("Search"), primary: true,
                                        enabled: root != nil && !scanning) { scan() }
                        WinDialogButton(title: tr("Keep the oldest"), enabled: !groups.isEmpty) { autoMark(keepNewest: false) }
                        WinDialogButton(title: tr("Keep the newest"), enabled: !groups.isEmpty) { autoMark(keepNewest: true) }
                        Spacer()
                        Text(summary).font(Win.body(11)).foregroundStyle(Win.textSecondary)
                    }
                }
                .padding(16)
                Divider().overlay(Win.divider)
                results
            }
        } footer: {
            WinDialogButton(title: tr("Move to Recycle Bin"), enabled: !marked.isEmpty && !scanning) { trashMarked() }
            WinDialogButton(title: tr("Close"), primary: true, action: close)
        }
        .onAppear { root = ex.currentDirectory }
    }

    private var summary: String {
        if scanning { return trp(progress, "%@ file scanned", "%@ files scanned") }
        guard scanned else { return "" }
        if !marked.isEmpty { return tr("%1$@ marked · %2$@", marked.count, FileItem.friendlySize(markedBytes)) }
        return tr("%1$@ groups · %2$@ wasted", groups.count, FileItem.friendlySize(wasted))
    }

    private var results: some View {
        Group {
            if !scanned {
                Text(scanning ? tr("Searching…") : tr("Pick a folder and search it for identical files."))
                    .font(Win.body(12)).foregroundStyle(Win.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(16)
            } else if groups.isEmpty {
                Text(tr("No duplicate files found."))
                    .font(Win.body(12)).foregroundStyle(Win.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(16)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(groups.prefix(1000).enumerated()), id: \.offset) { _, group in
                            Text("\(FileItem.friendlySize(group[0].size)) × \(group.count)")
                                .font(Win.body(11, weight: .semibold)).foregroundStyle(Win.textSecondary)
                                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 2)
                            ForEach(group) { f in row(f) }
                        }
                    }
                    .padding(.bottom, 6)
                }
                .frame(height: min(300, maxHeight - 80))
            }
        }
    }

    private func row(_ f: DuplicateFile) -> some View {
        HStack(spacing: 10) {
            WinCheckbox(checked: marked.contains(f.id)) {
                if marked.contains(f.id) { marked.remove(f.id) } else { marked.insert(f.id) }
            }
            Text(relative(f.url))
                .font(Win.body(12)).foregroundStyle(Win.text)
                .lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 12)
            Text(FileItem.winDate.string(from: f.modified))
                .font(Win.body(11)).foregroundStyle(Win.textTertiary)
            WinButton(padding: 6, height: 22) {
                ex.go(to: f.url.deletingLastPathComponent())
            } content: {
                Glyph(icon: .folderOutline, size: 12, color: Win.textSecondary, weight: 1.15)
            }
            .help(tr("Open file location"))
        }
        .padding(.horizontal, 16)
        .frame(height: 24)
    }

    private func relative(_ url: URL) -> String {
        guard let root else { return url.path }
        let base = root.standardizedFileURL.resolvingSymlinksInPath().path + "/"
        let p = url.standardizedFileURL.resolvingSymlinksInPath().path
        return p.hasPrefix(base) ? String(p.dropFirst(base.count)) : url.path
    }

    private func scan() {
        guard let root else { return }
        token.cancelled = true
        let t = CancelToken(); token = t
        scanning = true; scanned = false; groups = []; marked = []; progress = 0
        DispatchQueue.global(qos: .userInitiated).async {
            let found = DuplicateFinder.scan(root, token: t) { n in DispatchQueue.main.async { progress = n } }
            DispatchQueue.main.async {
                guard !t.cancelled else { return }
                groups = found; scanning = false; scanned = true
            }
        }
    }

    private func autoMark(keepNewest: Bool) {
        marked = Set(groups.flatMap { g in (keepNewest ? Array(g.dropLast()) : Array(g.dropFirst())).map(\.id) })
    }

    private func trashMarked() {
        // Never trash every copy of a group: the first unmarked-or-oldest one survives.
        var doomed: [URL] = []
        for g in groups {
            var hits = g.filter { marked.contains($0.id) }
            if hits.count == g.count { hits.removeFirst() }
            doomed += hits.map(\.url)
        }
        let items = doomed.compactMap { Loader.item(at: $0) }
        guard !items.isEmpty else { NSSound.beep(); return }
        close()
        ex.performDelete(items, permanent: false)
    }

    private func close() { token.cancelled = true; onClose() }
}

// MARK: - Image conversion

enum ImageTools {
    static let formats: [(label: String, type: UTType)] = [
        ("JPEG", .jpeg), ("PNG", .png), ("HEIC", .heic), ("TIFF", .tiff),
    ]
    static let sizes = [3840, 1920, 1280, 640]

    static func isImage(_ item: FileItem) -> Bool {
        !item.isDirectory && (UTType(filenameExtension: item.ext)?.conforms(to: .image) ?? false)
    }

    /// Writes a converted and/or downscaled copy next to `url`, keeping the
    /// metadata and the orientation. `type` nil keeps the source format.
    static func convert(_ url: URL, to type: UTType?, maxPixel: Int?) -> URL? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let srcType = CGImageSourceGetType(src) else { return nil }
        let outType = type ?? UTType(srcType as String) ?? .png
        let image: CGImage?
        if let maxPixel {
            image = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            ] as CFDictionary)
        } else {
            image = CGImageSourceCreateImageAtIndex(src, 0, nil)
        }
        guard let image else { return nil }
        let stem = url.deletingPathExtension().lastPathComponent
        let ext = outType == .jpeg ? "jpg" : (outType.preferredFilenameExtension ?? "img")
        let name = maxPixel.map { "\(stem) (\($0)px).\(ext)" } ?? "\(stem).\(ext)"
        let dest = Ops.uniqueURL(for: name, in: url.deletingLastPathComponent(), copySuffix: false)
        guard let out = CGImageDestinationCreateWithURL(dest as CFURL, outType.identifier as CFString, 1, nil)
        else { return nil }
        var props = (CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]) ?? [:]
        // The thumbnail is already rotated upright: drop the tag or it rotates twice.
        if maxPixel != nil {
            props[kCGImagePropertyOrientation] = 1
            if var tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
                tiff[kCGImagePropertyTIFFOrientation] = 1
                props[kCGImagePropertyTIFFDictionary] = tiff
            }
            props[kCGImagePropertyPixelWidth] = nil
            props[kCGImagePropertyPixelHeight] = nil
        }
        props[kCGImageDestinationLossyCompressionQuality] = 0.9
        CGImageDestinationAddImage(out, image, props as CFDictionary)
        guard CGImageDestinationFinalize(out) else { try? FileManager.default.removeItem(at: dest); return nil }
        return dest
    }

    static func menu(_ ex: Explorer, _ items: [FileItem]) -> MenuEntry {
        func run(_ type: UTType?, _ px: Int?) {
            let urls = items.map(\.url)
            ex.flash(tr("Converting images…"))
            DispatchQueue.global(qos: .userInitiated).async {
                let made = urls.compactMap { convert($0, to: type, maxPixel: px) }
                DispatchQueue.main.async {
                    ex.recordCreated(made)
                    ex.reload()
                    ex.flash(made.count == urls.count
                             ? trp(made.count, "Created %@ image", "Created %@ images")
                             : tr("%1$@ of %2$@ images converted", made.count, urls.count))
                }
            }
        }
        var sub: [MenuEntry] = [.head(tr("Convert to"))]
        sub += formats.map { f in MenuEntry(title: f.label) { run(f.type, nil) } }
        sub += [.sep(), .head(tr("Resize (longest side)"))]
        sub += sizes.map { px in MenuEntry(title: "\(px) px") { run(nil, px) } }
        return MenuEntry(title: tr("Convert image"), icon: .picture, submenu: sub)
    }
}
