import Foundation
import AppKit

struct ArchiveEntry {
    let path: String
    let size: Int64
    let modified: Date
    let isDirectory: Bool
    /// Position in the archive as `lsar` numbers it; only set for listings
    /// read through the unar helper, which extracts by index.
    var index: Int? = nil
}

/// Reads archives with the system's bsdtar (zip, 7z, the tar family, iso,
/// cab, cpio, lha) and, for what libarchive cannot do (RAR including
/// multi-volume sets, a lone .gz/.bz2/.xz, ARJ, ACE, StuffIt), with the
/// `unar`/`lsar` helpers bundled in Contents/Helpers (LGPL, see Vendor/unar).
enum Archives {
    static let readable: Set<String> = [
        "zip", "jar", "war", "ipa", "cbz", "xpi", "zipx",
        "7z", "iso", "cab", "cpio", "lha", "lzh",
        "tar", "gz", "tgz", "bz2", "tbz", "tbz2", "xz", "txz", "zst",
    ]
    /// Formats only the unar helper reads.
    private static let unarOnly: Set<String> = ["rar", "cbr", "arj", "ace", "sit", "sitx"]
    /// Compressors that wrap a tar for bsdtar, or one plain file for unar.
    private static let wrappers: Set<String> = ["gz", "bz2", "xz", "zst"]

    /// The bundled helper, if the app was built with it.
    private static func helper(_ name: String) -> URL? {
        helpers[name]
    }
    private static let helpers: [String: URL] = {
        var found: [String: URL] = [:]
        for name in ["unar", "lsar"] {
            let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/\(name)")
            if FileManager.default.isExecutableFile(atPath: url.path) { found[name] = url }
        }
        return found
    }()
    private static var hasUnar: Bool { helpers["unar"] != nil && helpers["lsar"] != nil }

    private static func wrapsTar(_ url: URL) -> Bool {
        url.deletingPathExtension().pathExtension.lowercased() == "tar"
    }

    static func isArchive(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if unarOnly.contains(ext) { return hasUnar }
        guard readable.contains(ext) else { return false }
        // "foo.tar.gz" reads through bsdtar; a bare "foo.gz" of one file only
        // lists through unar (zstd is not among its formats).
        if wrappers.contains(ext), !wrapsTar(url) { return ext != "zst" && hasUnar }
        return true
    }

    /// Whether unar, not bsdtar, is the first choice for this archive.
    private static func prefersUnar(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return unarOnly.contains(ext) || (wrappers.contains(ext) && !wrapsTar(url))
    }

    private static var cache: [String: (stamp: Date, entries: [ArchiveEntry])] = [:]
    private static var cacheOrder: [String] = []
    /// Archive listings run on the global concurrent queue (two panes can
    /// browse archives at once), so the cache needs its own lock.
    private static let cacheLock = NSLock()

    static func list(_ archive: URL) -> [ArchiveEntry] {
        let stamp = (try? archive.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate ?? .distantPast
        if let hit = cacheLock.withLock({ cache[archive.path] }), hit.stamp == stamp {
            return hit.entries
        }

        var entries = prefersUnar(archive) ? unarList(archive) : bsdtarList(archive)
        // libarchive lacks a few 7z/zip methods that unar has.
        if entries.isEmpty, !prefersUnar(archive), hasUnar { entries = unarList(archive) }
        cacheLock.withLock {
            cache[archive.path] = (stamp, entries)
            // Keep the cache from growing without bound as the user browses
            // archives across a long session.
            cacheOrder.removeAll { $0 == archive.path }
            cacheOrder.append(archive.path)
            while cacheOrder.count > 12 {
                cache.removeValue(forKey: cacheOrder.removeFirst())
            }
        }
        return entries
    }

    private static func bsdtarList(_ archive: URL) -> [ArchiveEntry] {
        let output = run(["/usr/bin/bsdtar", "-tvf", archive.path]).output
        return output.split(separator: "\n").compactMap { parse(String($0)) }
    }

    private static let unarDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        return f
    }()

    /// `lsar -j` lists every member with its index; stderr is kept apart so
    /// the JSON on stdout stays parseable.
    private static func unarList(_ archive: URL) -> [ArchiveEntry] {
        guard let lsar = helper("lsar") else { return [] }
        let out = run([lsar.path, "-ja", "-nr", archive.path], mergeError: false).output
        guard let data = out.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let contents = root["lsarContents"] as? [[String: Any]] else { return [] }
        var entries: [ArchiveEntry] = []
        for item in contents {
            guard var name = item["XADFileName"] as? String else { continue }
            if name.hasPrefix("./") { name.removeFirst(2) }
            let isDirectory = (item["XADIsDirectory"] as? NSNumber)?.boolValue ?? false || name.hasSuffix("/")
            while name.hasSuffix("/") { name.removeLast() }
            guard !name.isEmpty else { continue }
            let when = (item["XADLastModificationDate"] as? String).flatMap { unarDate.date(from: $0) }
            entries.append(ArchiveEntry(
                path: name,
                size: (item["XADFileSize"] as? NSNumber)?.int64Value ?? 0,
                modified: when ?? .distantPast,
                isDirectory: isDirectory,
                index: (item["XADIndex"] as? NSNumber)?.intValue))
        }
        return entries
    }

    /// `-rw-r--r--  0 user group  1234 Aug 20 00:15 path/to/file`
    private static func parse(_ line: String) -> ArchiveEntry? {
        let parts = line.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 9 else { return nil }
        let permissions = String(parts[0])
        guard let size = Int64(parts[4]) else { return nil }

        // The name starts after the three date fields, and may contain spaces.
        var name = parts[8...].joined(separator: " ")
        if let arrow = name.range(of: " -> ") { name = String(name[..<arrow.lowerBound]) }
        name = name.trimmingCharacters(in: .whitespaces)
        if name.hasPrefix("./") { name.removeFirst(2) }
        let isDirectory = permissions.hasPrefix("d") || name.hasSuffix("/")
        if name.hasSuffix("/") { name.removeLast() }
        guard !name.isEmpty else { return nil }

        let stamp = "\(parts[5]) \(parts[6]) \(parts[7])"
        return ArchiveEntry(path: name, size: size,
                            modified: date(from: stamp), isDirectory: isDirectory)
    }

    private static let listingDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MMM d HH:mm"
        return f
    }()

    private static let listingYear: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MMM d yyyy"
        return f
    }()

    private static func date(from text: String) -> Date {
        if let parsed = listingYear.date(from: text) { return parsed }
        guard let parsed = listingDate.date(from: text) else { return .distantPast }
        // The listing omits the year for recent entries, so graft this one on.
        let calendar = Calendar.current
        var components = calendar.dateComponents([.month, .day, .hour, .minute], from: parsed)
        components.year = calendar.component(.year, from: Date())
        return calendar.date(from: components) ?? parsed
    }

    /// The immediate children of a path inside the archive.
    static func children(of archive: URL, at inner: String) -> [FileItem] {
        let entries = list(archive)
        let prefix = inner.isEmpty ? "" : inner + "/"
        var seen = Set<String>()
        var items: [FileItem] = []

        for entry in entries {
            guard entry.path.hasPrefix(prefix) else { continue }
            let remainder = String(entry.path.dropFirst(prefix.count))
            guard !remainder.isEmpty else { continue }
            let components = remainder.split(separator: "/")
            let name = String(components[0])
            guard !seen.contains(name) else { continue }
            seen.insert(name)

            // A name with more path after it is a folder, whether or not the
            // archive bothered to store an entry for it.
            let isDirectory = components.count > 1 || entry.isDirectory
            let fullPath = prefix + name
            items.append(FileItem(
                url: archive.appendingPathComponent(fullPath),
                name: name,
                isDirectory: isDirectory,
                isPackage: false,
                isHidden: name.hasPrefix("."),
                isSymlink: false,
                size: isDirectory ? 0 : entry.size,
                modified: entry.modified,
                created: entry.modified,
                ext: isDirectory ? "" : (name as NSString).pathExtension))
        }
        return items
    }

    /// Extracts whole entries, or the entire archive when `entries` is empty.
    @discardableResult
    static func extract(_ archive: URL, entries: [String], to destination: URL) -> String? {
        try? FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        if prefersUnar(archive) { return unarExtract(archive, entries: entries, to: destination) }
        let error = bsdtarExtract(archive, entries: entries, to: destination)
        // The destination is always a fresh folder, so a second pass over a
        // half-extracted one only overwrites what the first pass wrote.
        if error != nil, hasUnar, unarExtract(archive, entries: entries, to: destination) == nil { return nil }
        return error
    }

    /// unar picks members by the indexes lsar printed, so a name never has to
    /// survive its wildcard matching; a folder stands for everything under it.
    private static func unarExtract(_ archive: URL, entries: [String], to destination: URL) -> String? {
        guard let unar = helper("unar") else { return tr("Error: %@", archive.lastPathComponent) }
        var arguments = [unar.path, "-q", "-D", "-f", "-nr", "-o", destination.path]
        if !entries.isEmpty {
            var indexes = Set<Int>()
            for member in unarList(archive) {
                guard let index = member.index else { continue }
                if entries.contains(where: { member.path == $0 || member.path.hasPrefix($0 + "/") }) {
                    indexes.insert(index)
                }
            }
            if indexes.isEmpty { return tr("Error: %@", archive.lastPathComponent) }
            arguments += ["-i", archive.path] + indexes.sorted().map(String.init)
        } else {
            arguments.append(archive.path)
        }
        let result = run(arguments)
        return result.status != 0 ? result.output : nil
    }

    private static func bsdtarExtract(_ archive: URL, entries: [String], to destination: URL) -> String? {
        var arguments = ["/usr/bin/bsdtar", "-x", "-f", archive.path, "-C", destination.path]
        if !entries.isEmpty {
            // Entry names come out of the archive, so they are untrusted: `--`
            // stops one that starts with a dash from becoming a bsdtar option
            // (`-P` would allow paths that escape the destination), and the
            // escaping stops glob characters from matching more than the user
            // selected. bsdtar's own default sanitising of `..` stays on.
            arguments.append("--")
            arguments += entries.map(literalPattern)
        }
        let result = run(arguments)
        // The exit status, not the wording: an entry named "Error_report.txt"
        // would doom a contains("Error") check, and out-of-space failures do
        // not always print the word.
        return result.status != 0 ? result.output : nil
    }

    /// Turns a member name into a pattern that matches exactly that name, by
    /// bracketing each character bsdtar's matcher treats as special.
    private static func literalPattern(_ entry: String) -> String {
        var out = ""
        for ch in entry {
            switch ch {
            case "*", "?", "[", "{": out.append("[\(ch)]")
            case "\\":               out.append("\\\\")
            default:                 out.append(ch)
            }
        }
        return out
    }

    /// Pulls one file out to a scratch folder so it can be opened.
    static func stage(_ archive: URL, entry: String) -> URL? {
        let scratch = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("winexp-archive")
            .appendingPathComponent(UUID().uuidString)
        if extract(archive, entries: [entry], to: scratch) != nil { return nil }
        let staged = scratch.appendingPathComponent(entry)
        return FileManager.default.fileExists(atPath: staged.path) ? staged : nil
    }

    /// A sensible folder name for "extract all", beside the archive.
    static func extractionFolder(for archive: URL) -> URL {
        var name = archive.deletingPathExtension().lastPathComponent
        if (name as NSString).pathExtension.lowercased() == "tar" {
            name = (name as NSString).deletingPathExtension
        }
        // "Game.part1.rar" belongs to a multi-volume set: name the folder "Game".
        if let part = name.range(of: #"\.part\d+$"#, options: [.regularExpression, .caseInsensitive]) {
            name.removeSubrange(part)
        }
        return Ops.uniqueURL(for: name, in: archive.deletingLastPathComponent(), copySuffix: false)
    }

    @discardableResult
    private static func run(_ arguments: [String], mergeError: Bool = true) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: arguments[0])
        process.arguments = Array(arguments.dropFirst())
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = mergeError ? pipe : FileHandle.nullDevice
        do { try process.run() } catch {
            return (1, tr("Error: %@", error.localizedDescription))
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }
}
