import AppKit

/// Which paths live on a network share, answered without contacting the server.
///
/// When a mounted NAS is switched off, whatever stats its mount point sits in
/// the kernel for minutes: `statfs`, `fileExists`, `URL(fileURLWithPath:)`
/// without `isDirectory`, even listing the folder that *contains* the mount
/// point. The mount table read with MNT_NOWAIT, `readlink` and `readdir` on
/// local folders do not, so everything the main thread needs is built on them.
enum Mounts {
    struct Volume {
        let path: String
        let source: String
        let isLocal: Bool
        let isBrowsable: Bool
        var url: URL { URL(fileURLWithPath: path, isDirectory: true) }
    }

    /// Pretend volumes, so that the self-test needs no server.
    nonisolated(unsafe) static var testVolumes: [Volume] = []

    static func table() -> [Volume] {
        let count = getfsstat(nil, 0, MNT_NOWAIT)
        guard count > 0 else { return testVolumes }
        var stats = Array(repeating: statfs(), count: Int(count) + 8)
        let found = getfsstat(&stats, Int32(stats.count * MemoryLayout<statfs>.stride), MNT_NOWAIT)
        return stats.prefix(Int(max(found, 0))).map {
            Volume(path: text($0.f_mntonname), source: text($0.f_mntfromname),
                   isLocal: $0.f_flags & UInt32(MNT_LOCAL) != 0,
                   isBrowsable: $0.f_flags & UInt32(MNT_DONTBROWSE) == 0)
        } + testVolumes
    }

    /// A C string stored inline, as `statfs` and `dirent` keep theirs.
    private static func text<T>(_ inline: T) -> String {
        withUnsafeBytes(of: inline) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    /// `path` with its symlinks followed as far as the first network mount,
    /// and that mount point if there is one. Nothing past it is looked at.
    static func resolve(_ path: String) -> (path: String, share: String?) {
        // Lowercased because the default file system ignores case, and so
        // may a path typed by hand.
        var shares: [String: String] = [:]
        for v in table() where !v.isLocal { shares[v.path.lowercased()] = v.path }
        guard !shares.isEmpty else { return (path, nil) }

        var pending = Array(path.split(separator: "/").map(String.init).reversed())
        var current = "", links = 0
        while let part = pending.popLast() {
            if part == "." { continue }
            if part == ".." { current = (current as NSString).deletingLastPathComponent; if current == "/" { current = "" }; continue }
            let next = current + "/" + part
            if let share = shares[next.lowercased()] {
                return (([share] + pending.reversed()).joined(separator: "/"), share)
            }
            var buffer = [UInt8](repeating: 0, count: Int(PATH_MAX))
            let length = buffer.withUnsafeMutableBytes { readlink(next, $0.baseAddress!.assumingMemoryBound(to: CChar.self), $0.count) }
            guard length > 0, links < 32 else { current = next; continue }
            links += 1
            let target = String(decoding: buffer.prefix(length), as: UTF8.self)
            if target.hasPrefix("/") { current = "" }
            pending += target.split(separator: "/").map(String.init).reversed()
        }
        return (current.isEmpty ? "/" : current, nil)
    }

    static func isRemote(_ path: String) -> Bool { resolve(path).share != nil }

    /// Lowercased names of the network shares mounted directly inside a local folder.
    static func shares(in folder: String) -> Set<String> {
        let here = resolve(folder)
        guard here.share == nil else { return [] }
        let base = here.path.lowercased()
        return Set(table().filter { !$0.isLocal && ($0.path as NSString).deletingLastPathComponent.lowercased() == base }
            .map { ($0.path as NSString).lastPathComponent.lowercased() })
    }

    /// What a local folder holds, without looking at any of the entries.
    static func entries(of folder: String) -> [(name: String, isDirectory: Bool)] {
        guard let dir = opendir(folder) else { return [] }
        defer { closedir(dir) }
        var out: [(String, Bool)] = []
        while let entry = readdir(dir) {
            let name = text(entry.pointee.d_name)
            if name != ".", name != ".." { out.append((name, entry.pointee.d_type == UInt8(DT_DIR))) }
        }
        return out
    }

    /// A file URL for a stored path. Foundation stats the disk to tell files
    /// from folders; on a share the caller's word is taken instead.
    static func url(_ path: String, isDirectory: Bool = true) -> URL {
        isRemote(path) ? URL(fileURLWithPath: path, isDirectory: isDirectory) : URL(fileURLWithPath: path)
    }

    /// Runs `question` and hands its answer to `then` on the main thread: right
    /// away for local paths, from a worker when a server has to reply.
    static func ask<T>(about paths: [String], _ question: @escaping () -> T, then: @escaping (T) -> Void) {
        guard paths.contains(where: isRemote) else { then(question()); return }
        DispatchQueue.global(qos: .userInitiated).async {
            let answer = question()
            DispatchQueue.main.async { then(answer) }
        }
    }
}
