import Foundation
import AppKit

// MARK: - Model

struct TransferJob: Identifiable {
    enum Kind: String {
        case copy = "Copying", move = "Moving", delete = "Deleting"
        case compress = "Compressing", extract = "Extracting", download = "Downloading", upload = "Uploading"
        var label: String { tr(rawValue) }
    }
    enum State: Equatable { case waiting, running, finished, cancelled, failed(String) }
    /// What to do when the destination already holds an item with the same name.
    /// Folders merge under every policy but `rename`; it settles the files inside.
    enum Conflict: Hashable { case rename, replace, skip, newer }

    let id = UUID()
    let kind: Kind
    let sources: [URL]
    let destination: URL?
    var conflict: Conflict = .rename
    /// Per-item answers, by source path, that override `conflict`.
    var decisions: [String: Conflict] = [:]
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
    /// Items that made way for a replacement and are now in the Recycle Bin.
    var replaced: [(original: URL, trashed: URL)] = []
    var failures: [TransferFailure] = []
    var paused = false
    /// Set for work that is not a plain copy or move (archives). Runs on the
    /// worker, returns what it created, throws `TransferRun.Halt.cancelled`.
    var operation: ((TransferContext) throws -> [URL])?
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
        guard bytesTotal > 0 else {
            guard filesTotal > 0, state != .finished else { return state == .finished ? 1 : 0 }
            return min(1, Double(filesDone) / Double(filesTotal))
        }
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

/// What an archive operation needs from the queue while it runs.
struct TransferContext {
    let isCancelled: () -> Bool
    /// Items done so far out of a total, and the one being handled.
    let progress: (_ done: Int, _ total: Int, _ name: String) -> Void
}

// MARK: - Queue

final class TransferQueue: ObservableObject {
    static let shared = TransferQueue()

    @Published private(set) var jobs: [TransferJob] = []
    @Published var panelOpen = false

    private let worker = DispatchQueue(label: "com.winexplorer.transfers", qos: .userInitiated)
    private var cancelled = Set<UUID>()
    private var paused = Set<UUID>()
    /// Guards both sets; signalled when a job is resumed or cancelled.
    private let cancelLock = NSCondition()
    private var pausedAt: [UUID: Date] = [:]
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
                 decisions: [String: TransferJob.Conflict] = [:],
                 operation: ((TransferContext) throws -> [URL])? = nil,
                 onFinish: ((TransferJob) -> Void)? = nil) {
        var job = TransferJob(kind: kind, sources: sources, destination: destination)
        job.conflict = conflict
        job.decisions = decisions
        job.operation = operation
        job.filesTotal = sources.count
        jobs.append(job)
        if let onFinish { completion[job.id] = onFinish }
        pump()
    }

    func cancel(_ id: UUID) {
        cancelLock.withLock { _ = cancelled.insert(id); paused.remove(id); cancelLock.broadcast() }
        if let i = jobs.firstIndex(where: { $0.id == id }), jobs[i].state == .waiting {
            jobs[i].state = .cancelled
            // The job will never run: settle its id now, or the set grows
            // with every cancelled-while-waiting job for the whole session.
            cancelLock.withLock { _ = cancelled.remove(id) }
            // A waiting job that never runs would otherwise leave its
            // completion closure — and everything it captures — in the dict.
            completion.removeValue(forKey: id)?(jobs[i])
        }
    }

    /// Holds a job where it is; the worker waits before the next block.
    func togglePause(_ id: UUID) {
        guard let i = jobs.firstIndex(where: { $0.id == id }), jobs[i].isActive else { return }
        jobs[i].paused.toggle()
        let hold = jobs[i].paused
        if hold { pausedAt[id] = Date() }
        else if let since = pausedAt.removeValue(forKey: id) {
            // Time spent on hold does not count against the average speed.
            jobs[i].startedAt = jobs[i].startedAt?.addingTimeInterval(Date().timeIntervalSince(since))
        }
        cancelLock.withLock {
            if hold { paused.insert(id) } else { paused.remove(id) }
            cancelLock.broadcast()
        }
    }

    /// Drops a finished job from the list, when it is about to be run again.
    func forget(_ id: UUID) { jobs.removeAll { $0.id == id && !$0.isActive } }

    func clearFinished() {
        jobs.removeAll { !$0.isActive }
    }

    // MARK: Running

    private func pump() {
        guard !running, let next = jobs.firstIndex(where: { $0.state == .waiting }) else { return }
        running = true
        jobs[next].state = .running
        jobs[next].startedAt = Date()
        let job = jobs[next]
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
                // Job settled: its flags have no further meaning.
                self.cancelLock.withLock { self.cancelled.remove(job.id); self.paused.remove(job.id) }
                self.pausedAt[job.id] = nil
                if let started = result.startedAt, Date().timeIntervalSince(started) > 10, !NSApp.isActive {
                    NSApp.requestUserAttention(.informationalRequest)
                }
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
            if jobs[i].paused { continue }
            let delta = jobs[i].bytesDone - jobs[i].sampleBytes
            jobs[i].sampleBytes = jobs[i].bytesDone
            jobs[i].speeds.append(Double(max(0, delta)) / 0.5)
            if jobs[i].speeds.count > 60 { jobs[i].speeds.removeFirst() }
        }
        if !any { sampler?.invalidate(); sampler = nil }
        DockProgress.show(any ? overallFraction : nil)
    }

    /// Waits while the job is on hold; true once it has been cancelled. Called
    /// from the copy loop: a synchronous hop to the main thread here would jank
    /// the UI, and deadlock if main were ever blocked on a modal panel.
    private func shouldStop(_ id: UUID) -> Bool {
        cancelLock.lock(); defer { cancelLock.unlock() }
        while paused.contains(id), !cancelled.contains(id) { cancelLock.wait() }
        return cancelled.contains(id)
    }

    /// Publishes the running figures, leaving what the main thread owns alone.
    private func publish(_ snapshot: TransferJob) {
        DispatchQueue.main.async {
            guard let i = self.jobs.firstIndex(where: { $0.id == snapshot.id }) else { return }
            self.jobs[i].bytesTotal = snapshot.bytesTotal
            self.jobs[i].filesTotal = snapshot.filesTotal
            self.jobs[i].bytesDone = snapshot.bytesDone
            self.jobs[i].filesDone = snapshot.filesDone
            self.jobs[i].currentName = snapshot.currentName
            self.jobs[i].failures = snapshot.failures
        }
    }

    private func perform(_ job: TransferJob) -> TransferJob {
        guard let operation = job.operation else {
            return TransferRun(job, stopped: { [unowned self] in shouldStop(job.id) },
                               report: { [unowned self] in publish($0) }).run()
        }
        var job = job
        let id = job.id
        let context = TransferContext(isCancelled: { [unowned self] in shouldStop(id) }) { [unowned self] done, total, name in
            job.filesDone = done; job.filesTotal = total; job.currentName = name
            publish(job)
        }
        do {
            job.created = try operation(context)
            job.state = .finished
            job.filesDone = job.filesTotal
        } catch TransferRun.Halt.cancelled {
            job.state = .cancelled
        } catch {
            job.state = .failed(error.localizedDescription)
        }
        return job
    }
}

// MARK: - Dock

/// A progress bar on the Dock icon, visible while the window is not.
enum DockProgress {
    private static let bar: NSProgressIndicator = {
        let b = NSProgressIndicator(frame: NSRect(x: 8, y: 8, width: 112, height: 14))
        b.style = .bar; b.isIndeterminate = false; b.minValue = 0; b.maxValue = 1
        return b
    }()

    static func show(_ fraction: Double?) {
        let tile = NSApp.dockTile
        guard let fraction else {
            if tile.contentView != nil { tile.contentView = nil; tile.display() }
            return
        }
        if tile.contentView == nil {
            let icon = NSImageView(frame: NSRect(x: 0, y: 0, width: 128, height: 128))
            icon.image = NSApp.applicationIconImage
            icon.addSubview(bar)
            tile.contentView = icon
        }
        bar.doubleValue = fraction
        tile.display()
    }
}
