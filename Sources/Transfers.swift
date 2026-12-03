import Foundation
import AppKit

// MARK: - Model

struct TransferJob: Identifiable {
    enum Kind: String {
        case copy = "Copying", move = "Moving", delete = "Deleting"
        var label: String { tr(rawValue) }
    }
    enum State: Equatable { case waiting, running, finished, cancelled, failed(String) }
    /// What to do when the destination already holds an item with the same name.
    enum Conflict { case rename, replace, skip }

    let id = UUID()
    let kind: Kind
    let sources: [URL]
    let destination: URL?
    var conflict: Conflict = .rename
    var state: State = .waiting
    var bytesTotal: Int64 = 0
    var bytesDone: Int64 = 0
    var filesTotal: Int = 0
    var filesDone: Int = 0
    var currentName: String = ""
    var startedAt: Date? = nil
    /// Paths produced by the job, for undo.
    var created: [URL] = []
    var moved: [(from: URL, to: URL)] = []
    /// Bytes per second, one sample every half second, for the speed graph.
    var speeds: [Double] = []
    var sampleBytes: Int64 = 0

    var percent: Int { Int((fraction * 100).rounded(.down)) }

    /// Average of the last couple of seconds, steadier than the last sample.
    var currentSpeed: Double {
        let recent = speeds.suffix(10)
        let avg = recent.isEmpty ? 0 : recent.reduce(0, +) / Double(recent.count)
        if avg > 1 { return avg }
        // Slow share: no bytes landed in the window. Fall back to the overall
        // average so the ETA doesn't flick back to "Calculating…".
        guard let startedAt, bytesDone > 0 else { return 0 }
        return Double(bytesDone) / max(Date().timeIntervalSince(startedAt), 0.5)
    }

    var remainingText: String {
        guard state == .running, currentSpeed > 1, bytesTotal > bytesDone else { return tr("Calculating…") }
        let s = Double(bytesTotal - bytesDone) / currentSpeed
        return s < 5 ? tr("A few seconds") : tr("About %@", TransferJob.timeText(s))
    }

    var fraction: Double {
        guard bytesTotal > 0 else { return state == .finished ? 1 : 0 }
        return min(1, Double(bytesDone) / Double(bytesTotal))
    }

    var isActive: Bool { state == .waiting || state == .running }

    /// "12.4 MB of 300 MB", the way Explorer's copy dialog reads.
    var sizeText: String {
        tr("%1$@ of %2$@", FileItem.friendlySize(bytesDone), FileItem.friendlySize(bytesTotal))
    }

    var rateText: String {
        guard let startedAt, state == .running else { return "" }
        let elapsed = Date().timeIntervalSince(startedAt)
        guard elapsed > 0.6, bytesDone > 0 else { return "" }
        let perSecond = Double(bytesDone) / elapsed
        let remaining = Double(bytesTotal - bytesDone) / max(perSecond, 1)
        return tr("%1$@/s, %2$@ left", FileItem.friendlySize(Int64(perSecond)), TransferJob.timeText(remaining))
    }

    static func timeText(_ seconds: Double) -> String {
        if seconds < 60 { return trp(Int(seconds.rounded()), "%@ second", "%@ seconds") }
        if seconds < 3600 { return trp(Int((seconds / 60).rounded()), "%@ minute", "%@ minutes") }
        return tr("%@ hours", String(format: "%.1f", seconds / 3600))
    }
}

// MARK: - Queue

final class TransferQueue: ObservableObject {
    static let shared = TransferQueue()

    @Published private(set) var jobs: [TransferJob] = []
    @Published var panelOpen = false

    private let worker = DispatchQueue(label: "com.winexplorer.transfers", qos: .userInitiated)
    private var cancelled = Set<UUID>()
    private let cancelLock = NSLock()
    private var completion: [UUID: (TransferJob) -> Void] = [:]
    private var running = false
    private var sampler: Timer?

    var active: [TransferJob] { jobs.filter(\.isActive) }
    var hasActive: Bool { !active.isEmpty }

    var overallFraction: Double {
        let running = active
        guard !running.isEmpty else { return 0 }
        return running.map(\.fraction).reduce(0, +) / Double(running.count)
    }

    var summary: String {
        let running = active
        guard let first = running.first else { return "" }
        if running.count > 1 { return tr("%1$@ %2$@ sets of items", first.kind.label, running.count) }
        return tr("%1$@ %2$@ of %3$@ items", first.kind.label, first.filesDone, first.filesTotal)
    }

    // MARK: Submitting work

    func enqueue(kind: TransferJob.Kind, sources: [URL], to destination: URL?,
                 conflict: TransferJob.Conflict = .rename,
                 onFinish: ((TransferJob) -> Void)? = nil) {
        var job = TransferJob(kind: kind, sources: sources, destination: destination)
        job.conflict = conflict
        job.filesTotal = sources.count
        jobs.append(job)
        if let onFinish { completion[job.id] = onFinish }
        pump()
    }

    func cancel(_ id: UUID) {
        cancelLock.withLock { cancelled.insert(id) }
        if let i = jobs.firstIndex(where: { $0.id == id }), jobs[i].state == .waiting {
            jobs[i].state = .cancelled
            // The job will never run: settle its id now, or the set grows
            // with every cancelled-while-waiting job for the whole session.
            cancelLock.withLock { cancelled.remove(id) }
            // A waiting job that never runs would otherwise leave its
            // completion closure — and everything it captures — in the dict.
            completion.removeValue(forKey: id)?(jobs[i])
        }
    }

    func clearFinished() {
        jobs.removeAll { !$0.isActive }
    }

    // MARK: Running

    private func pump() {
        guard !running, let next = jobs.firstIndex(where: { $0.state == .waiting }) else { return }
        running = true
        let job = jobs[next]
        jobs[next].state = .running
        jobs[next].startedAt = Date()
        startSampler()
        // Like Explorer, stay quiet for quick jobs; show the progress dialog
        // only once one is clearly taking a while.
        let id = job.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.jobs.first(where: { $0.id == id })?.state == .running else { return }
            self.panelOpen = true
        }

        worker.async { [weak self] in
            guard let self else { return }
            let result = self.perform(job)
            DispatchQueue.main.async {
                if let i = self.jobs.firstIndex(where: { $0.id == job.id }) {
                    self.jobs[i] = result
                }
                // Job settled: its cancel flag has no further meaning.
                self.cancelLock.withLock { self.cancelled.remove(job.id) }
                self.completion.removeValue(forKey: job.id)?(result)
                self.running = false
                self.pump()
                if !self.hasActive {
                    // Tidy finished rows away once the queue drains.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                        if !self.hasActive && !self.panelOpen { self.clearFinished() }
                    }
                }
            }
        }
    }

    private func startSampler() {
        guard sampler == nil else { return }
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.sample() }
        RunLoop.main.add(t, forMode: .common)
        sampler = t
    }

    private func sample() {
        var any = false
        for i in jobs.indices where jobs[i].state == .running {
            any = true
            let delta = jobs[i].bytesDone - jobs[i].sampleBytes
            jobs[i].sampleBytes = jobs[i].bytesDone
            jobs[i].speeds.append(Double(max(0, delta)) / 0.5)
            if jobs[i].speeds.count > 60 { jobs[i].speeds.removeFirst() }
        }
        if !any { sampler?.invalidate(); sampler = nil }
    }

    private func isCancelled(_ id: UUID) -> Bool {
        // Checked in the copy loop, once per megabyte and per directory
        // child: a synchronous hop to the main thread here both janks the
        // UI and deadlocks if main is ever blocked on a modal panel.
        cancelLock.withLock { cancelled.contains(id) }
    }

    private func update(_ id: UUID, _ change: @escaping (inout TransferJob) -> Void) {
        DispatchQueue.main.async {
            guard let i = self.jobs.firstIndex(where: { $0.id == id }) else { return }
            change(&self.jobs[i])
        }
    }

    private func perform(_ job: TransferJob) -> TransferJob {
        var job = job
        let fm = FileManager.default

        // Measure first so the progress bar means something; keep the
        // per-source sizes so a same-volume rename advances it accurately.
        var totalBytes: Int64 = 0
        var totalFiles = 0
        var perSource: [(bytes: Int64, files: Int)] = []
        for url in job.sources {
            let (bytes, files) = Transfers.measure(url)
            perSource.append((bytes, files))
            totalBytes += bytes
            totalFiles += files
        }
        job.bytesTotal = totalBytes
        job.filesTotal = totalFiles
        update(job.id) { $0.bytesTotal = totalBytes; $0.filesTotal = totalFiles }
        for (index, source) in job.sources.enumerated() {
            if isCancelled(job.id) { job.state = .cancelled; return job }

            // A folder cannot be taken inside itself. Windows refuses with the
            // same message; without this the same-volume move fails in rename(2)
            // but a copy would recurse until the disk filled.
            if job.kind != .delete, let destination = job.destination {
                let src = source.standardizedFileURL.path
                let dst = destination.standardizedFileURL.path
                if dst == src || dst.hasPrefix(src + "/") {
                    job.state = .failed(tr("You can't move or copy “%@” into itself.", source.lastPathComponent))
                    return job
                }
            }

            do {
                switch job.kind {
                case .delete:
                    try fm.removeItem(at: source)
                    job.filesDone += 1
                    update(job.id) { $0.filesDone += 1; $0.currentName = source.lastPathComponent }

                case .move:
                    guard let destination = job.destination else { continue }
                    guard let target = Transfers.target(for: source, in: destination,
                                                        policy: job.conflict, copySuffix: false) else {
                        job.bytesDone += perSource[index].bytes
                        job.filesDone += perSource[index].files
                        // Snapshot before escaping: the closure runs on main
                        // while the worker keeps mutating `job` here.
                        let done = job.bytesDone, files = job.filesDone
                        update(job.id) { $0.bytesDone = done; $0.filesDone = files }
                        continue
                    }
                    if Transfers.sameVolume(source, destination) {
                        try fm.moveItem(at: source, to: target)
                        job.moved.append((source, target))
                        job.bytesDone += perSource[index].bytes
                        job.filesDone += perSource[index].files
                        let done = job.bytesDone, files = job.filesDone
                        let name = source.lastPathComponent
                        update(job.id) {
                            $0.bytesDone = done
                            $0.filesDone = files
                            $0.currentName = name
                        }
                    } else {
                        try copyTree(source, to: target, job: &job)
                        // copyTree returns quietly on cancel: the copy is partial,
                        // so the original must stay and the leftovers go.
                        if isCancelled(job.id) {
                            try? fm.removeItem(at: target)
                            job.state = .cancelled
                            return job
                        }
                        do {
                            try fm.removeItem(at: source)
                            job.moved.append((source, target))
                        } catch {
                            // The copy landed but the original refused to go.
                            // Record the copy as created, so the undo stack can
                            // delete it, instead of leaving it untracked.
                            job.created.append(target)
                            job.state = .failed(tr("Copied “%1$@” but could not delete the original: %2$@", source.lastPathComponent, error.localizedDescription))
                            return job
                        }
                    }

                case .copy:
                    guard let destination = job.destination else { continue }
                    // Windows names every copy collision "name - Copy", not
                    // just the ones landing in the source's own folder.
                    guard let target = Transfers.target(for: source, in: destination,
                                                        policy: job.conflict, copySuffix: true) else {
                        job.bytesDone += perSource[index].bytes
                        job.filesDone += perSource[index].files
                        let done = job.bytesDone, files = job.filesDone
                        update(job.id) { $0.bytesDone = done; $0.filesDone = files }
                        continue
                    }
                    var isDir: ObjCBool = false
                    fm.fileExists(atPath: source.path, isDirectory: &isDir)
                    if !isDir.boolValue, Transfers.sameVolume(source, destination),
                       clonefile(source.path, target.path, 0) == 0 {
                        // APFS copy-on-write clone: instant, occupies no space
                        // until either copy changes. Filesystem declines
                        // (exFAT, network mounts) -> ordinary copy below.
                        job.created.append(target)
                        job.bytesDone += perSource[index].bytes
                        job.filesDone += perSource[index].files
                        let done = job.bytesDone, files = job.filesDone
                        let name = source.lastPathComponent
                        update(job.id) {
                            $0.bytesDone = done
                            $0.filesDone = files
                            $0.currentName = name
                        }
                    } else {
                        try copyTree(source, to: target, job: &job)
                        if isCancelled(job.id) {
                            try? fm.removeItem(at: target)   // partial copy
                            job.state = .cancelled
                            return job
                        }
                        job.created.append(target)
                    }
                }
            } catch {
                job.state = .failed(error.localizedDescription)
                return job
            }
        }

        job.state = isCancelled(job.id) ? .cancelled : .finished
        job.bytesDone = job.bytesTotal
        return job
    }

    /// Copies a file or directory, reporting progress as it goes.
    private func copyTree(_ source: URL, to target: URL, job: inout TransferJob) throws {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: source.path, isDirectory: &isDir) else { return }

        if isDir.boolValue && !Transfers.isPackage(source) {
            try fm.createDirectory(at: target, withIntermediateDirectories: true)
            let children = (try? fm.contentsOfDirectory(at: source, includingPropertiesForKeys: nil))
                ?? []
            for child in children {
                if isCancelled(job.id) { return }
                try copyTree(child, to: target.appendingPathComponent(child.lastPathComponent),
                             job: &job)
            }
        } else {
            try copyFile(source, to: target, job: &job)
        }
    }

    private func copyFile(_ source: URL, to target: URL, job: inout TransferJob) throws {
        let fm = FileManager.default
        let id = job.id
        update(id) { $0.currentName = source.lastPathComponent }

        // Packages and anything unreadable as a stream fall back to a plain copy.
        guard let input = try? FileHandle(forReadingFrom: source) else {
            try fm.copyItem(at: source, to: target)
            job.filesDone += 1
            update(id) { $0.filesDone += 1 }
            return
        }
        defer { try? input.close() }

        fm.createFile(atPath: target.path, contents: nil)
        guard let output = try? FileHandle(forWritingTo: target) else {
            try? input.close()
            try fm.copyItem(at: source, to: target)
            return
        }
        defer { try? output.close() }

        // Big blocks: small SMB writes are what makes network copies crawl.
        // One progress update per chunk keeps the speed samples smooth.
        let chunkSize = 4 << 20          // 4 MB
        while true {
            if isCancelled(id) { return }
            let more: Bool = autoreleasepool {
                let chunk = input.readData(ofLength: chunkSize)
                if chunk.isEmpty { return false }
                output.write(chunk)
                job.bytesDone += Int64(chunk.count)
                let done = job.bytesDone
                update(id) { $0.bytesDone = done }
                return true
            }
            if !more { break }
        }

        job.filesDone += 1
        let done = job.bytesDone, files = job.filesDone
        update(id) { $0.bytesDone = done; $0.filesDone = files }

        // Carry over the modification date, as a copy should.
        if let attrs = try? fm.attributesOfItem(atPath: source.path),
           let modified = attrs[.modificationDate] {
            try? fm.setAttributes([.modificationDate: modified], ofItemAtPath: target.path)
        }
    }
}

// MARK: - Helpers

enum Transfers {
    /// Where `source` lands in `destination`, or nil to skip it. Pasting into
    /// the folder the item already lives in always renames; elsewhere the
    /// conflict policy decides. Replace trashes the old item, so it can be
    /// recovered (Windows overwrites in place).
    static func target(for source: URL, in destination: URL,
                       policy: TransferJob.Conflict, copySuffix: Bool) -> URL? {
        let fm = FileManager.default
        let natural = destination.appendingPathComponent(source.lastPathComponent)
        let samePlace = source.deletingLastPathComponent().standardizedFileURL.path
            == destination.standardizedFileURL.path
        if policy == .rename || samePlace || !fm.fileExists(atPath: natural.path) {
            return Ops.uniqueURL(for: source.lastPathComponent, in: destination, copySuffix: copySuffix)
        }
        if policy == .skip { return nil }
        if (try? fm.trashItem(at: natural, resultingItemURL: nil)) == nil {
            try? fm.removeItem(at: natural)
        }
        return natural
    }

    /// Sources whose name is already taken in `destination` by a different item.
    static func conflicts(_ sources: [URL], in destination: URL) -> [URL] {
        let fm = FileManager.default
        let dst = destination.standardizedFileURL.path
        return sources.filter {
            $0.deletingLastPathComponent().standardizedFileURL.path != dst
                && fm.fileExists(atPath: destination.appendingPathComponent($0.lastPathComponent).path)
        }
    }

    static func measure(_ url: URL) -> (bytes: Int64, files: Int) {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return (0, 0) }
        if !isDir.boolValue || isPackage(url) {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return (Int64(size), 1)
        }
        var bytes: Int64 = 0, files = 0
        let walker = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey],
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
        let idA = (try? a.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier
        let idB = (try? b.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier
        guard let x = idA as? NSObject, let y = idB as? NSObject else { return false }
        return x == y
    }
}
