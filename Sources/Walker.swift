import Foundation

/// Walks folder trees by name alone, on several threads.
///
/// Reading a folder gives the name and type of what it holds at no extra cost;
/// dates, sizes and tags take a trip to the disk per file, which over millions
/// of files is what made a search last minutes. So the walk only offers names,
/// and whoever asked looks further into the few that fit.
final class Walker: @unchecked Sendable {
    /// Called from several threads at once.
    typealias Visit = (_ folder: String, _ name: String, _ isDirectory: Bool) -> Void

    private let gate = NSCondition()
    /// Folders still to read. `later` holds what is seldom looked for (hidden
    /// and system folders, caches), read once `ready` is empty.
    private var ready: [String], later: [String] = []
    private var busy = 0, visited = 0, stopped = false
    private var progress = (visited: 0, at: Date())
    private let threads = DispatchGroup()
    private let skip: Set<String>, showHidden: Bool, visit: Visit

    private static let seldom: Set<String> = ["Library", "System", "private", "usr", "opt", "node_modules", "Caches"]

    /// `skip`: folders offered by name but not entered.
    init(roots: [String], skip: Set<String>, showHidden: Bool, visit: @escaping Visit) {
        ready = roots.reversed()   // the last one is taken first
        self.skip = skip.union(roots)
        self.showHidden = showHidden
        self.visit = visit
    }

    func start() {
        for _ in 0..<min(8, ProcessInfo.processInfo.activeProcessorCount) {
            threads.enter()
            // Own threads and not a queue's: one may stay stuck on a disk that
            // does not answer, and the policy set in `work` is per thread.
            let t = Thread { self.work(); self.threads.leave() }
            t.qualityOfService = .userInitiated
            t.stackSize = 1 << 20
            t.start()
        }
    }

    func stop() {
        gate.lock(); stopped = true; gate.broadcast(); gate.unlock()
    }

    /// Waits a moment; true once the walk is over. A disk or server that has
    /// not answered for `patience` seconds ends it too.
    func wait(_ seconds: TimeInterval, patience: TimeInterval = 30) -> Bool {
        if threads.wait(timeout: .now() + seconds) == .success { return true }
        gate.lock(); defer { gate.unlock() }
        if visited != progress.visited { progress = (visited, Date()) }
        return stopped || Date().timeIntervalSince(progress.at) > patience
    }

    private func work() {
        // Cloud folders are read as far as they are on this Mac: looking for a
        // name must not download them.
        setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        while true {
            gate.lock()
            while ready.isEmpty, later.isEmpty, busy > 0, !stopped { gate.wait() }
            let late = ready.isEmpty
            guard !stopped, let folder = ready.popLast() ?? later.popLast() else { gate.broadcast(); gate.unlock(); return }
            busy += 1
            gate.unlock()
            let found = read(folder, late: late)
            gate.lock()
            ready += found.ready; later += found.later
            busy -= 1
            gate.broadcast()
            gate.unlock()
        }
    }

    private func read(_ folder: String, late: Bool) -> (ready: [String], later: [String]) {
        var ready: [String] = [], later: [String] = [], count = 0
        guard let dir = opendir(folder) else { return (ready, later) }
        defer { closedir(dir) }
        let base = folder == "/" ? "/" : folder + "/"
        while let entry = readdir(dir) {
            let name = withUnsafeBytes(of: &entry.pointee.d_name) {
                String(decoding: $0.prefix(Int(entry.pointee.d_namlen)), as: UTF8.self)
            }
            if name == "." || name == ".." { continue }
            count += 1
            if count % 16 == 0 {
                gate.lock(); visited += 16; let over = stopped; gate.unlock()
                if over { break }
            }
            let hidden = name.hasPrefix(".")
            if hidden && !showHidden { continue }
            var info = stat(), type = entry.pointee.d_type
            if type == UInt8(DT_UNKNOWN), lstat(base + name, &info) == 0, info.st_mode & S_IFMT == S_IFDIR { type = UInt8(DT_DIR) }
            guard type == UInt8(DT_DIR) else { visit(folder, name, false); continue }
            let path = base + name
            if skip.contains(path) { visit(folder, name, true); continue }
            if !showHidden, lstat(path, &info) == 0, info.st_flags & UInt32(UF_HIDDEN) != 0 { continue }
            visit(folder, name, true)
            if late || hidden || Self.seldom.contains(name) { later.append(path) } else { ready.append(path) }
        }
        gate.lock(); visited += 1; gate.unlock()
        return (ready, later)
    }
}
