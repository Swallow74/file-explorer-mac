import SwiftUI
import AppKit

// MARK: - Running helpers

/// Runs a command-line tool, line by line and cancellable.
///
/// In a session of its own: with no terminal to ask on, bsdtar reads the
/// password from standard input, so it never shows up in the process list.
enum Subprocess {
    static func run(_ arguments: [String], in folder: URL? = nil, input: String? = nil, mergeError: Bool = true,
                    environment extra: [String: String] = [:],
                    isCancelled: () -> Bool = { false },
                    onLine: ((String) -> Void)? = nil) -> (status: Int32, output: String) {
        var out: [Int32] = [0, 0], inp: [Int32] = [0, 0]
        guard pipe(&out) == 0 else { return (1, Transfers.posix(errno).localizedDescription) }
        guard pipe(&inp) == 0 else { close(out[0]); close(out[1]); return (1, Transfers.posix(errno).localizedDescription) }
        defer { close(out[0]) }

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, inp[0], 0)
        posix_spawn_file_actions_adddup2(&actions, out[1], 1)
        if mergeError { posix_spawn_file_actions_adddup2(&actions, out[1], 2) }
        else { posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0) }
        if let folder { posix_spawn_file_actions_addchdir_np(&actions, folder.path) }

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))

        // A UTF-8 locale whatever the app was started from: in the plain C one
        // the tools garble accented names, in others they translate the dates.
        var environment = ProcessInfo.processInfo.environment
        environment["LC_ALL"] = "en_US.UTF-8"
        environment.merge(extra) { $1 }
        var argv = arguments.map { strdup($0) } + [nil]
        var envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { argv.forEach { free($0) }; envp.forEach { free($0) } }

        var pid: pid_t = 0
        let failed = posix_spawn(&pid, arguments[0], &actions, &attributes, &argv, &envp)
        close(inp[0]); close(out[1])
        // Writing to a tool that has already quit must not take the app down.
        _ = fcntl(inp[1], F_SETNOSIGPIPE, 1)
        if failed == 0, let input {
            // Aside: a script longer than the pipe holds would otherwise wait
            // for a tool that is itself waiting to be read.
            let bytes = Array((input + "\n").utf8), end = inp[1]
            DispatchQueue.global(qos: .userInitiated).async {
                var sent = 0
                while sent < bytes.count {
                    let n = bytes[sent...].withUnsafeBytes { write(end, $0.baseAddress, $0.count) }
                    if n <= 0 { break }
                    sent += n
                }
                close(end)
            }
        } else { close(inp[1]) }
        guard failed == 0 else { return (1, tr("Error: %@", Transfers.posix(failed).localizedDescription)) }

        var data = Data(), pending = Data(), buffer = [UInt8](repeating: 0, count: 64 << 10)
        var killed = false
        while true {
            if !killed, isCancelled() { kill(pid, SIGTERM); killed = true }
            var p = pollfd(fd: out[0], events: Int16(POLLIN), revents: 0)
            if poll(&p, 1, 100) == 0 { continue }
            let n = read(out[0], &buffer, buffer.count)
            if n < 0, errno == EINTR { continue }
            if n <= 0 { break }
            data.append(contentsOf: buffer[0..<n])
            guard let onLine else { continue }
            pending.append(contentsOf: buffer[0..<n])
            while let end = pending.firstIndex(of: 10) {
                onLine(String(decoding: pending[pending.startIndex..<end], as: UTF8.self))
                pending.removeSubrange(pending.startIndex...end)
            }
            // The caller is following along; keep only the tail, for the error.
            if data.count > 8192 { data = Data(data.suffix(4096)) }
        }
        var status: Int32 = 0
        while waitpid(pid, &status, 0) < 0, errno == EINTR {}
        let code = status & 0x7f == 0 ? (status >> 8) & 0xff : 128 + (status & 0x7f)
        return (code, String(decoding: data, as: UTF8.self))
    }
}

// MARK: - Creating

enum ArchiveFormat: String, CaseIterable, Identifiable {
    case zip, sevenZip = "7z", tarGz = "tar.gz", tarXz = "tar.xz", tarZst = "tar.zst", tar
    var id: String { rawValue }
    var ext: String { rawValue }
    /// Only zip can be written encrypted by the system's tool.
    var takesPassword: Bool { self == .zip }

    func options(_ level: ArchiveLevel) -> [String] {
        let n = [ArchiveLevel.fast: 1, .normal: 6, .best: 9][level] ?? 0
        switch self {
        case .zip: return level == .store ? ["zip:compression=store"] : ["zip:compression-level=\(n)"]
        case .sevenZip: return level == .store ? ["7zip:compression=store"] : ["7zip:compression-level=\(n)"]
        case .tarGz: return ["gzip:compression-level=\(n)"]
        case .tarXz: return ["xz:compression-level=\(n)"]
        case .tarZst: return ["zstd:compression-level=\(level == .best ? 19 : max(1, n))"]
        case .tar: return []
        }
    }
}

enum ArchiveLevel: String, CaseIterable, Hashable { case store, fast, normal, best }

enum ArchiveError: LocalizedError {
    case passwordNeeded, failed(String)
    var errorDescription: String? {
        switch self {
        case .passwordNeeded: return tr("This archive is protected by a password.")
        case .failed(let output): return output.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}

extension Archives {
    static func suggestedName(_ urls: [URL]) -> String {
        guard urls.count == 1, let one = urls.first else { return tr("Archive") }
        return (try? one.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            ? one.lastPathComponent : one.deletingPathExtension().lastPathComponent
    }

    static func create(_ urls: [URL], at target: URL, format: ArchiveFormat, level: ArchiveLevel = .normal,
                       password: String = "", context: TransferContext? = nil) throws {
        var options = format.options(level)
        if !password.isEmpty, format.takesPassword { options.append("zip:encryption=aes256") }
        // Without the Mac-only extras, which other systems show as junk files.
        var arguments = ["/usr/bin/bsdtar", "-a", "-cv", "-f", target.path, "--no-mac-metadata", "--exclude", ".DS_Store",
                         "-s", "#^\\./##"]
        if !options.isEmpty { arguments += ["--options", options.joined(separator: ",")] }
        // "./" keeps a name that starts with a dash or an @ from being read as
        // an option; the substitution above takes it off the stored name.
        for url in urls { arguments += ["-C", url.deletingLastPathComponent().path, "./" + url.lastPathComponent] }

        let total = context == nil ? 0 : urls.reduce(0) { $0 + Transfers.measure($1).files }
        var done = 0
        let r = Subprocess.run(arguments, input: password.isEmpty ? nil : password,
                               isCancelled: { context?.isCancelled() ?? false }) { line in
            guard line.hasPrefix("a ") else { return }
            done += 1
            context?.progress(min(done, total), total, (String(line.dropFirst(2)) as NSString).lastPathComponent)
        }
        if context?.isCancelled() ?? false { try? FileManager.default.removeItem(at: target); throw TransferRun.Halt.cancelled }
        guard r.status == 0 else {
            try? FileManager.default.removeItem(at: target)
            let errors = r.output.split(separator: "\n").filter { !$0.hasPrefix("a ") }.suffix(6).joined(separator: "\n")
            throw ArchiveError.failed(errors)
        }
    }
}

// MARK: - From the file list

struct PasswordPrompt: Identifiable {
    let id = UUID()
    let archive: URL
    /// True after a password that did not work.
    let retry: Bool
    let unlock: (String) -> Void
}

extension Explorer {
    /// `password` is asked for only when the archive turns out to need one.
    func runExtraction(_ archive: URL, entries: [String], to destination: URL, password: String? = nil,
                       then finish: (() -> Void)? = nil) {
        var problem: Error?
        TransferQueue.shared.enqueue(kind: .extract, sources: [archive], to: destination, operation: { context in
            let total = entries.isEmpty ? Archives.list(archive).count : 0
            var done = 0
            do {
                try Archives.unpack(archive, entries: entries, to: destination, password: password,
                                    isCancelled: context.isCancelled) { name in
                    done += 1
                    context.progress(min(done, max(total, 1)), max(total, 1), name)
                }
            } catch {
                // The folder was made for this: nothing of the user's is in it.
                try? FileManager.default.removeItem(at: destination)
                problem = error
                throw error
            }
            return [destination]
        }) { [weak self] job in
            guard let self else { return }
            if case .passwordNeeded? = problem as? ArchiveError {
                TransferQueue.shared.forget(job.id)
                self.sheet = .password(PasswordPrompt(archive: archive, retry: password != nil) { typed in
                    self.runExtraction(archive, entries: entries, to: destination, password: typed, then: finish)
                })
                return
            }
            if let finish, job.state == .finished { finish(); return }
            if job.state == .finished {
                self.settle(job)
                self.flash(tr("Extracted to %@", destination.lastPathComponent))
            } else if let problem, job.state != .cancelled {
                self.sheet = .error(tr("Could not extract the archive.\n%@", problem.localizedDescription))
            }
            self.reload()
            if job.state == .finished, self.currentDirectory?.path == destination.deletingLastPathComponent().path {
                self.reveal(destination.path)
            }
        }
    }

    /// Opens one file from inside an archive, by way of a scratch folder.
    func openMember(_ archive: URL, entry: String, name: String) {
        let scratch = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("winexp-archive").appendingPathComponent(UUID().uuidString)
        runExtraction(archive, entries: [entry], to: scratch) {
            let staged = scratch.appendingPathComponent(entry)
            if FileManager.default.fileExists(atPath: staged.path) { NSWorkspace.shared.open(staged) }
            else { self.sheet = .error(tr("Could not extract “%@” from the archive.", name)) }
        }
    }

    func compress(_ urls: [URL], to target: URL, format: ArchiveFormat, level: ArchiveLevel, password: String) {
        TransferQueue.shared.enqueue(kind: .compress, sources: urls, to: target.deletingLastPathComponent(), operation: { context in
            try Archives.create(urls, at: target, format: format, level: level, password: password, context: context)
            return [target]
        }) { [weak self] job in
            guard let self else { return }
            self.settle(job)
            self.reload()
            guard job.state == .finished else { return }
            self.flash(tr("Created %@", target.lastPathComponent))
            if self.currentDirectory?.path == target.deletingLastPathComponent().path { self.reveal(target.path) }
        }
    }
}

// MARK: - Dialogs

struct CompressDialog: View {
    let ex: Explorer
    let urls: [URL]
    let onClose: () -> Void
    @State private var name: String
    @State private var format = ArchiveFormat.zip
    @State private var level = ArchiveLevel.normal
    @State private var password = ""

    init(ex: Explorer, urls: [URL], onClose: @escaping () -> Void) {
        self.ex = ex; self.urls = urls; self.onClose = onClose
        _name = State(initialValue: Archives.suggestedName(urls))
    }

    private var valid: Bool { Ops.isValidName(name.trimmingCharacters(in: .whitespaces)) && ex.currentDirectory != nil }

    private func create() {
        guard valid, let dir = ex.currentDirectory else { return }
        let file = name.trimmingCharacters(in: .whitespaces) + "." + format.ext
        onClose()
        ex.compress(urls, to: Ops.uniqueURL(for: file, in: dir, copySuffix: false), format: format, level: level,
                    password: format.takesPassword ? password : "")
    }

    var body: some View {
        WinDialog(title: tr("Add to archive"), width: 470, onClose: onClose) {
            VStack(alignment: .leading, spacing: 14) {
                field(tr("Name:")) {
                    TextField("", text: $name).textFieldStyle(.plain).onSubmit(create).dialogField()
                }
                field(tr("Format:")) {
                    WinSegmented(options: ArchiveFormat.allCases.map { (label: $0.rawValue, value: $0) }, selection: $format)
                }
                if format != .tar {
                    field(tr("Compression:")) {
                        WinSegmented(options: levels, selection: $level)
                    }
                }
                if format.takesPassword {
                    field(tr("Password:")) {
                        SecureField(tr("Optional"), text: $password).textFieldStyle(.plain).onSubmit(create).dialogField()
                    }
                    if !password.isEmpty {
                        Text(tr("AES-256. File names stay visible; Windows needs 7-Zip or similar to open it."))
                            .font(Win.body(11)).foregroundStyle(Win.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(20)
        } footer: {
            WinDialogButton(title: tr("Create"), primary: true, enabled: valid, action: create)
            WinDialogButton(title: tr("Cancel"), action: onClose)
        }
        .onChange(of: format) { _, f in if f != .zip && f != .sevenZip && level == .store { level = .normal } }
    }

    private var levels: [(label: String, value: ArchiveLevel)] {
        let all = [(label: tr("None"), value: ArchiveLevel.store), (label: tr("Fast"), value: .fast),
                   (label: tr("Normal"), value: .normal), (label: tr("Best"), value: .best)]
        return format == .zip || format == .sevenZip ? all : Array(all.dropFirst())
    }

    private func field<V: View>(_ label: String, @ViewBuilder _ content: () -> V) -> some View {
        HStack(spacing: 12) {
            Text(label).font(Win.body(12)).foregroundStyle(Win.textSecondary).frame(width: 90, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }
    }
}

struct PasswordDialog: View {
    let prompt: PasswordPrompt
    let onClose: () -> Void
    @State private var password = ""
    @FocusState private var focused: Bool

    private func unlock() {
        guard !password.isEmpty else { return }
        onClose()
        prompt.unlock(password)
    }

    var body: some View {
        WinDialog(title: prompt.archive.lastPathComponent, width: 420, onClose: onClose) {
            VStack(alignment: .leading, spacing: 12) {
                Text(prompt.retry ? tr("That password did not work. Try again.") : tr("This archive is protected by a password."))
                    .font(Win.body(12)).foregroundStyle(Win.text)
                SecureField(tr("Password"), text: $password).textFieldStyle(.plain)
                    .focused($focused).onSubmit(unlock).dialogField()
            }
            .padding(20)
        } footer: {
            WinDialogButton(title: tr("OK"), primary: true, enabled: !password.isEmpty, action: unlock)
            WinDialogButton(title: tr("Cancel"), action: onClose)
        }
        .onAppear { focused = true }
    }
}

extension View {
    /// The boxed look of a text field in a dialog.
    func dialogField() -> some View {
        font(Win.body(12)).foregroundStyle(Win.text)
            .padding(.horizontal, 10).frame(height: 30)
            .background(WinRR(radius: 4).fill(Win.field))
            .overlay(WinRR(radius: 4).stroke(Win.stroke, lineWidth: 1))
    }
}
