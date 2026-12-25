import Foundation

/// One item a transfer could not handle. `destination` is the folder it was
/// headed for, so "Try again" can resume exactly there.
struct TransferFailure: Identifiable {
    let id = UUID()
    let source: URL
    let destination: URL?
    let message: String
}

/// Carries out one job on the queue's worker thread.
///
/// Files go through copyfile(3): permissions, dates, ACLs, tags and every other
/// extended attribute survive, links stay links, and a full disk or a dropped
/// share comes back as an error instead of an exception. A problem with one
/// item is recorded and the rest carries on.
final class TransferRun {
    enum Halt: Error { case cancelled, fatal }

    private(set) var job: TransferJob
    /// Waits while the job is paused; true once it has been cancelled.
    private let stopped: () -> Bool
    private let report: (TransferJob) -> Void
    private var lastReport = Date.distantPast
    private let fm = FileManager.default
    /// Measured size of each top-level source, so instant steps (a rename, a
    /// skipped item) advance the bar by the right amount without a second walk.
    private var sizes: [String: (bytes: Int64, files: Int)] = [:]

    init(_ job: TransferJob, stopped: @escaping () -> Bool, report: @escaping (TransferJob) -> Void) {
        self.job = job; self.stopped = stopped; self.report = report
    }

    func run() -> TransferJob {
        for url in job.sources {
            if stopped() { job.state = .cancelled; return job }
            let m = Transfers.measure(url)
            sizes[url.path] = m
            job.bytesTotal += m.bytes
            job.filesTotal += m.files
        }
        progress(force: true)

        if let shortage = missingSpace() {
            job.failures = job.sources.map { TransferFailure(source: $0, destination: job.destination, message: shortage) }
            job.state = .failed(shortage)
            return job
        }

        for (i, source) in job.sources.enumerated() {
            do {
                if stopped() { throw Halt.cancelled }
                try handle(source)
            } catch Halt.cancelled {
                job.state = .cancelled
                return job
            } catch {
                // Disk full, volume gone: nothing after this one can succeed.
                let message = job.failures.last?.message ?? error.localizedDescription
                job.failures += job.sources.dropFirst(i + 1).map {
                    TransferFailure(source: $0, destination: job.destination, message: message)
                }
                break
            }
        }

        if let first = job.failures.first {
            job.state = .failed(job.failures.count == 1 ? first.message
                : trp(job.failures.count, "%@ item could not be transferred.", "%@ items could not be transferred."))
        } else {
            job.state = .finished
            job.bytesDone = job.bytesTotal
        }
        return job
    }

    // MARK: Top level

    private func handle(_ source: URL) throws {
        guard let destination = job.destination else {
            do { try fm.removeItem(at: source); account(source) }
            catch { try fail(source, nil, error) }
            return
        }
        // A folder cannot be taken inside itself. Windows refuses with the
        // same message; a copy would otherwise recurse until the disk filled.
        let src = source.standardizedFileURL.path, dst = destination.standardizedFileURL.path
        if dst == src || dst.hasPrefix(src + "/") {
            job.failures.append(TransferFailure(source: source, destination: destination,
                message: tr("You can't move or copy “%@” into itself.", source.lastPathComponent)))
            return
        }
        try place(source, in: destination, policy: job.decisions[source.path] ?? job.conflict)
    }

    /// Puts `source` inside `destination`, settling a name clash by `policy`.
    private func place(_ source: URL, in destination: URL, policy: TransferJob.Conflict) throws {
        let name = source.lastPathComponent
        let natural = destination.appendingPathComponent(name, isDirectory: false)
        let samePlace = source.deletingLastPathComponent().standardizedFileURL.path
            == destination.standardizedFileURL.path
        guard Transfers.exists(natural) else { try land(source, at: natural, replacing: false); return }
        if policy == .rename || samePlace {
            try land(source, at: Ops.uniqueURL(for: name, in: destination, copySuffix: job.kind == .copy),
                     replacing: false)
            return
        }
        // Folders merge, as in Windows: the policy settles the files inside.
        if Transfers.isPlainFolder(source), Transfers.isPlainFolder(natural) {
            try merge(source, into: natural, policy: policy)
            return
        }
        switch policy {
        case .skip: account(source)
        case .newer where Transfers.modified(source) <= Transfers.modified(natural): account(source)
        default: try land(source, at: natural, replacing: true)
        }
    }

    private func merge(_ source: URL, into target: URL, policy: TransferJob.Conflict) throws {
        let children: [String]
        do { children = try fm.contentsOfDirectory(atPath: source.path) }
        catch { try fail(source, target.deletingLastPathComponent(), error); return }
        for child in children {
            if stopped() { throw Halt.cancelled }
            try place(source.appendingPathComponent(child, isDirectory: false), in: target, policy: policy)
        }
        // rmdir only takes an empty folder: whatever was skipped stays put.
        if job.kind == .move { rmdir(source.path) }
    }

    /// Copies or moves `source` to `target`. When replacing, the old item goes
    /// to the Recycle Bin only once the new one is complete beside it.
    private func land(_ source: URL, at target: URL, replacing: Bool) throws {
        job.currentName = source.lastPathComponent
        let folder = target.deletingLastPathComponent()

        if job.kind == .move, Transfers.sameVolume(source, folder) {
            do {
                if replacing { try retire(target) }
                try fm.moveItem(at: source, to: target)
                job.moved.append((source, target))
                account(source, measureAt: target)
            } catch { try fail(source, folder, error) }
            return
        }

        let staging = replacing
            ? folder.appendingPathComponent(".\(target.lastPathComponent).fe-\(UUID().uuidString.prefix(8))", isDirectory: false)
            : target
        let whole: Bool
        do { whole = try copyTree(source, to: staging, parent: folder) }
        catch { try? fm.removeItem(at: staging); throw error }
        guard Transfers.exists(staging) else { return }   // failed outright, already recorded
        if replacing {
            // An incomplete copy must not take the place of a complete item.
            guard whole else { try? fm.removeItem(at: staging); return }
            do { try retire(target); try fm.moveItem(at: staging, to: target) }
            catch { try? fm.removeItem(at: staging); try fail(source, folder, error); return }
        }
        guard job.kind == .move, whole else { job.created.append(target); return }
        do {
            try fm.removeItem(at: source)
            job.moved.append((source, target))
        } catch {
            // Track the copy so Undo can remove it, instead of leaving it orphaned.
            job.created.append(target)
            job.failures.append(TransferFailure(source: source, destination: nil,
                message: tr("Copied “%1$@” but could not delete the original: %2$@",
                            source.lastPathComponent, error.localizedDescription)))
        }
    }

    /// Clears the way for a replacement: to the Recycle Bin, or for good on a
    /// volume that has none.
    private func retire(_ old: URL) throws {
        var trashed: NSURL?
        if (try? fm.trashItem(at: old, resultingItemURL: &trashed)) != nil {
            if let trashed = trashed as URL? { job.replaced.append((old, trashed)) }
        } else {
            try fm.removeItem(at: old)
        }
    }

    // MARK: Copying

    /// Returns false when anything inside could not be copied.
    private func copyTree(_ source: URL, to target: URL, parent: URL) throws -> Bool {
        if stopped() { throw Halt.cancelled }
        var info = stat()
        guard lstat(source.path, &info) == 0 else { try fail(source, parent, Transfers.posix(errno)); return false }
        switch info.st_mode & S_IFMT {
        case S_IFDIR:
            let children: [String]
            do {
                children = try fm.contentsOfDirectory(atPath: source.path)
                try fm.createDirectory(at: target, withIntermediateDirectories: false)
            } catch { try fail(source, parent, error); return false }
            var whole = true
            for child in children {
                if try !copyTree(source.appendingPathComponent(child, isDirectory: false),
                                 to: target.appendingPathComponent(child, isDirectory: false),
                                 parent: target) { whole = false }
            }
            // Last, so a read-only folder does not lock its own children out
            // and its date is not bumped by them.
            copyfile(source.path, target.path, nil, copyfile_flags_t(COPYFILE_METADATA | COPYFILE_NOFOLLOW))
            return whole
        case S_IFREG, S_IFLNK:
            do { try copyFile(source, to: target, size: Int64(info.st_size)); return true }
            catch let halt as Halt { throw halt }
            catch { try? fm.removeItem(at: target); try fail(source, parent, error); return false }
        default:
            // Sockets, pipes and devices: opening one could block for good.
            try fail(source, parent, Transfers.posix(ENOTSUP))
            return false
        }
    }

    private func copyFile(_ source: URL, to target: URL, size: Int64) throws {
        job.currentName = source.lastPathComponent
        let base = job.bytesDone
        let watch = Watch { [unowned self] copied in
            if stopped() { return false }
            job.bytesDone = base + copied
            progress()
            return true
        }
        let state = copyfile_state_alloc()
        defer { copyfile_state_free(state) }
        let callback: copyfile_callback_t = { what, stage, state, _, _, context in
            guard let context, what == COPYFILE_COPY_DATA, stage == COPYFILE_PROGRESS else { return COPYFILE_CONTINUE }
            var copied: off_t = 0
            copyfile_state_get(state, UInt32(COPYFILE_STATE_COPIED), &copied)
            return Unmanaged<Watch>.fromOpaque(context).takeUnretainedValue().step(Int64(copied))
                ? COPYFILE_CONTINUE : COPYFILE_QUIT
        }
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(callback, to: UnsafeRawPointer.self))
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), Unmanaged.passUnretained(watch).toOpaque())
        // Big blocks: small SMB writes are what makes network copies crawl.
        var block: UInt32 = 4 << 20
        copyfile_state_set(state, UInt32(COPYFILE_STATE_BSIZE), &block)

        // CLONE makes same-volume copies instant on APFS and falls back to a
        // full copy elsewhere; it never follows links nor overwrites.
        var result = withExtendedLifetime(watch) {
            copyfile(source.path, target.path, state, copyfile_flags_t(COPYFILE_CLONE | COPYFILE_NOFOLLOW_SRC))
        }
        if result != 0, [ENOTSUP, EPERM, EINVAL, ENOATTR].contains(errno) {
            // A volume that refuses the metadata still takes the contents.
            unlink(target.path)
            result = withExtendedLifetime(watch) {
                copyfile(source.path, target.path, state,
                         copyfile_flags_t(COPYFILE_DATA | COPYFILE_EXCL | COPYFILE_NOFOLLOW_SRC))
            }
            if result == 0, let date = try? fm.attributesOfItem(atPath: source.path)[.modificationDate] {
                try? fm.setAttributes([.modificationDate: date], ofItemAtPath: target.path)
            }
        }
        if result != 0 {
            let code = errno
            if code == ECANCELED || stopped() { unlink(target.path); throw Halt.cancelled }
            throw Transfers.posix(code)
        }
        job.bytesDone = base + size
        job.filesDone += 1
        progress()
    }

    private final class Watch {
        let step: (Int64) -> Bool
        init(_ step: @escaping (Int64) -> Bool) { self.step = step }
    }

    // MARK: Bookkeeping

    private func progress(force: Bool = false) {
        guard force || Date().timeIntervalSince(lastReport) > 0.05 else { return }
        lastReport = Date()
        report(job)
    }

    private func account(_ source: URL, measureAt landed: URL? = nil) {
        let m = sizes[source.path] ?? Transfers.measure(landed ?? source)
        job.bytesDone += m.bytes
        job.filesDone += m.files
        progress()
    }

    /// Records the failure; rethrows as fatal what would fail for every other item too.
    private func fail(_ source: URL, _ destination: URL?, _ error: Error) throws {
        job.failures.append(TransferFailure(source: source, destination: destination,
            message: tr("“%1$@”: %2$@", source.lastPathComponent, error.localizedDescription)))
        progress(force: true)
        if Transfers.isFatal(error) { throw Halt.fatal }
    }

    /// Says so before the first byte when the destination cannot hold the job.
    private func missingSpace() -> String? {
        guard let destination = job.destination, job.kind == .copy || job.kind == .move else { return nil }
        // Same volume: a rename or a clone, neither needs room.
        let needed = job.sources.filter { !Transfers.sameVolume($0, destination) }
            .reduce(Int64(0)) { $0 + (sizes[$1.path]?.bytes ?? 0) }
        guard needed > 0, let free = Transfers.freeSpace(destination), needed > free else { return nil }
        return tr("There is not enough space on “%1$@”: %2$@ needed, %3$@ free.",
                  Transfers.volumeName(destination), FileItem.friendlySize(needed), FileItem.friendlySize(free))
    }
}

// MARK: - Helpers

enum Transfers {
    /// True for anything at that path, a broken link included.
    static func exists(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0
    }

    /// A folder to walk into: not a link to one, not a bundle.
    static func isPlainFolder(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR && !isPackage(url)
    }

    static func modified(_ url: URL) -> Date {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date) ?? .distantPast
    }

    static func posix(_ code: Int32) -> Error {
        NSError(domain: NSPOSIXErrorDomain, code: Int(code),
                userInfo: [NSLocalizedDescriptionKey: String(cString: strerror(code))])
    }

    static func isFatal(_ error: Error) -> Bool {
        let e = error as NSError
        let code = (e.domain == NSPOSIXErrorDomain ? e : e.userInfo[NSUnderlyingErrorKey] as? NSError)
            .flatMap { $0.domain == NSPOSIXErrorDomain ? Int32($0.code) : nil }
        return e.code == CocoaError.fileWriteOutOfSpace.rawValue && e.domain == NSCocoaErrorDomain
            || code.map { [ENOSPC, EDQUOT, EROFS, ENODEV, ENXIO, ENOTCONN, ETIMEDOUT, EHOSTDOWN].contains($0) } ?? false
    }

    /// Room left for a copy, purgeable space included; nil when the volume does not say.
    static func freeSpace(_ url: URL) -> Int64? {
        var s = statfs()
        guard statfs(url.path, &s) == 0, s.f_blocks > 0 else { return nil }
        let plain = Int64(s.f_bavail) * Int64(s.f_bsize)
        let purgeable = (try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage ?? 0
        return max(plain, purgeable)
    }

    static func volumeName(_ url: URL) -> String {
        (try? url.resourceValues(forKeys: [.volumeLocalizedNameKey]))?.volumeLocalizedName ?? url.lastPathComponent
    }

    /// Sources whose name is already taken in `destination` by a different item.
    static func conflicts(_ sources: [URL], in destination: URL) -> [URL] {
        let dst = destination.standardizedFileURL.path
        return sources.filter {
            $0.deletingLastPathComponent().standardizedFileURL.path != dst
                && exists(destination.appendingPathComponent($0.lastPathComponent, isDirectory: false))
        }
    }

    static func measure(_ url: URL) -> (bytes: Int64, files: Int) {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return (0, 1) }
        guard info.st_mode & S_IFMT == S_IFDIR else { return (Int64(info.st_size), 1) }
        var bytes: Int64 = 0, files = 0
        let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey],
                                                    options: [], errorHandler: { _, _ in true })
        while let child = walker?.nextObject() as? URL {
            let values = try? child.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
            if values?.isDirectory == true { continue }
            bytes += Int64(values?.fileSize ?? 0)
            files += 1
        }
        return (bytes, max(files, 1))
    }

    static func isPackage(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) == true
    }

    static func sameVolume(_ a: URL, _ b: URL) -> Bool {
        var x = stat(), y = stat()
        return lstat(a.path, &x) == 0 && stat(b.path, &y) == 0 && x.st_dev == y.st_dev
    }
}
