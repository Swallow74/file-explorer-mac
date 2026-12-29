import SwiftUI
import AppKit

/// Browsing and transferring over SSH, through the system's own `sftp`: keys,
/// agent, Keychain and ~/.ssh/config all work as they do in Terminal, and File
/// Explorer never reads any of them. One connection per server is kept open
/// and shared, so only the first command pays for signing in.
enum SFTP {
    struct Failure: LocalizedError { let message: String; var errorDescription: String? { message } }

    // MARK: Addresses

    /// Remote items travel through the app as file URLs under a folder that
    /// does not exist. Whatever expects a local file simply fails to find it;
    /// a real remote path could have hit a local file of the same name.
    private static let root = "/.sftp/"

    static func url(_ server: String, _ path: String) -> URL {
        URL(fileURLWithPath: root + server + (path.hasPrefix("/") ? path : "/" + path), isDirectory: false)
    }

    static func parse(_ url: URL) -> (server: String, path: String)? {
        guard url.isFileURL, url.path.hasPrefix(root) else { return nil }
        let rest = url.path.dropFirst(root.count)
        guard let slash = rest.firstIndex(of: "/") else { return rest.isEmpty ? nil : (String(rest), "/") }
        return (String(rest[..<slash]), String(rest[slash...]))
    }

    /// "sftp://user@host:port/path"; without a path, the account's home folder.
    static func location(from address: String) -> Location? {
        guard let c = URLComponents(string: address), ["sftp", "ssh"].contains(c.scheme?.lowercased() ?? ""), let host = c.host else { return nil }
        let server = (c.user.map { $0 + "@" } ?? "") + host + (c.port.map { ":\($0)" } ?? "")
        return destination(server) == nil ? nil : .sftp(server, c.path == "/" ? "" : c.path)
    }

    static func address(_ server: String, _ path: String) -> String { "sftp://" + server + path }

    /// Host and port for the command line. Strict on purpose: a "host" that
    /// starts with a dash would be read as an option.
    static func destination(_ server: String) -> (host: String, port: Int?)? {
        let pattern = #/^(?:([A-Za-z0-9_][A-Za-z0-9._+-]*)@)?([A-Za-z0-9][A-Za-z0-9._-]*)(?::(\d{1,5}))?$/#
        guard let m = server.wholeMatch(of: pattern) else { return nil }
        return ((m.1.map { $0 + "@" } ?? "") + m.2, m.3.flatMap { Int($0) })
    }

    // MARK: Running commands

    /// Extra ssh options; tests point them at their own server.
    nonisolated(unsafe) static var extraOptions: [String] =
        ProcessInfo.processInfo.environment["WINEXP_SSH"]?.split(separator: " ").map(String.init) ?? []
    nonisolated(unsafe) private static var known = Set<String>()
    private static let gate = NSLock()

    /// Folder for the shared connections' sockets. Short, as socket paths have
    /// to be, and used only if it is ours alone.
    private static let sockets: String? = {
        let dir = "/tmp/fe-\(getuid())"
        mkdir(dir, 0o700)
        var info = stat()
        guard lstat(dir, &info) == 0, info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid(), info.st_mode & 0o077 == 0 else { return nil }
        return dir
    }()

    private static func options(_ server: String) -> [String]? {
        guard let to = destination(server) else { return nil }
        var o = ["-o", "ConnectTimeout=15", "-o", "ServerAliveInterval=15", "-o", "LogLevel=ERROR", "-o", "BatchMode=no"]
        if let sockets { o += ["-o", "ControlMaster=auto", "-o", "ControlPath=\(sockets)/%C", "-o", "ControlPersist=600"] }
        if let port = to.port { o += ["-o", "Port=\(port)"] }
        return o + extraOptions
    }

    /// A name as sftp reads it back unchanged. It takes one command per line,
    /// and a line can even run a local program, so control characters are out.
    static func quote(_ path: String) throws -> String {
        guard !path.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else {
            throw Failure(message: tr("“%@” has characters in its name that cannot be sent to a server.", (path as NSString).lastPathComponent))
        }
        return "\"" + path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// Runs sftp commands and returns what they printed, their own echo aside.
    /// `onLine` also gets which command each line belongs to. A command that
    /// starts with a dash may fail without stopping the ones after it.
    @discardableResult
    static func run(_ server: String, _ commands: [String], isCancelled: @escaping () -> Bool = { false },
                    onCommand: ((Int) -> Void)? = nil, onLine: ((Int, String) -> Void)? = nil) throws -> [String] {
        guard let options = options(server), let to = destination(server) else {
            throw Failure(message: tr("“%@” is not a valid server address.", server))
        }
        // The first command signs in; others wait, so a password is asked once.
        gate.lock()
        let first = !known.contains(server)
        if !first { gate.unlock() }
        defer { if first { gate.unlock() } }

        var lines: [String] = [], started = 0
        let result = Subprocess.run(["/usr/bin/sftp"] + options + ["-b", "-", to.host], input: commands.joined(separator: "\n"),
                                    environment: ["SSH_ASKPASS": Bundle.main.executablePath ?? "", "SSH_ASKPASS_REQUIRE": "force",
                                                  AskPass.flag: "1"],
                                    isCancelled: isCancelled) { raw in
            let line = raw.trimmingCharacters(in: .controlCharacters)   // messages end in CR LF
            if line.hasPrefix("sftp> ") { onCommand?(started); started += 1 } else { lines.append(line); onLine?(started - 1, line) }
        }
        if isCancelled() { throw TransferRun.Halt.cancelled }
        if first, started > 0 { known.insert(server) }
        guard result.status == 0 else {
            let text = lines.filter { !$0.isEmpty && !$0.hasPrefix("Connection closed") }.suffix(5).joined(separator: "\n")
            throw Failure(message: text.isEmpty ? tr("Could not connect to “%@”.", server) : text)
        }
        return lines
    }

    /// Closes the shared connections; they would outlive the app otherwise.
    static func disconnectAll() {
        for server in known {
            guard let options = options(server), let to = destination(server) else { continue }
            _ = Subprocess.run(["/usr/bin/ssh"] + options + ["-O", "exit", to.host])
        }
        known = []
    }

    // MARK: Files

    static func list(_ server: String, _ path: String, showHidden: Bool) throws -> (path: String, items: [FileItem]) {
        let lines = try run(server, (path.isEmpty ? [] : ["cd " + quote(path)]) + ["pwd", "ls -lan"])
        let marker = "Remote working directory: "
        let here = lines.first { $0.hasPrefix(marker) }.map { String($0.dropFirst(marker.count)) } ?? path
        let items: [FileItem] = lines.compactMap { line in
            guard let e = Listing.parse(line), e.name != ".", e.name != "..", !e.name.contains("/"),
                  showHidden || !e.name.hasPrefix(".") else { return nil }
            let folder = e.kind == "d"
            return FileItem(url: url(server, join(here, e.name)), name: e.name, isDirectory: folder, isPackage: false,
                            isHidden: e.name.hasPrefix("."), isSymlink: e.kind == "l", size: folder ? 0 : e.size,
                            modified: e.modified, created: .distantPast, ext: folder ? "" : (e.name as NSString).pathExtension, mode: e.mode)
        }
        return (here, items)
    }

    static func join(_ folder: String, _ name: String) -> String { folder.hasSuffix("/") ? folder + name : folder + "/" + name }

    /// sftp has no recursive delete: the tree is walked and emptied bottom-up.
    /// Links are removed, never followed.
    static func delete(_ server: String, _ items: [FileItem]) throws {
        var commands: [String] = []
        func add(_ item: FileItem) throws {
            guard let path = parse(item.url)?.path else { return }
            guard item.isDirectory else { commands.append(try "rm " + quote(path)); return }
            for child in try list(server, path, showHidden: true).items { try add(child) }
            commands.append(try "rmdir " + quote(path))
        }
        for item in items { try add(item) }
        try run(server, commands)
    }

    /// Fetches into a scratch folder beside the destination; from there the
    /// normal engine puts everything in place, merging and replacing as usual.
    static func download(_ sources: [URL], to destination: URL, conflict: TransferJob.Conflict,
                         decisions: [String: TransferJob.Conflict], context: TransferContext) throws -> [URL] {
        let fm = FileManager.default
        let staging = destination.appendingPathComponent(".fe-download-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        var staged: [URL] = [], mapped: [String: TransferJob.Conflict] = [:], problems: [String] = []
        for (server, group) in Dictionary(grouping: sources, by: { parse($0)?.server ?? "" }) {
            let commands = try group.map {
                try "-get -rp \(quote(parse($0)?.path ?? "")) \(quote(staging.appendingPathComponent($0.lastPathComponent, isDirectory: false).path))"
            }
            // One that came only in part is reported and left out, not put in place.
            var partial = Set<Int>()
            try run(server, commands, isCancelled: context.isCancelled, onCommand: { n in
                if group.indices.contains(n) { context.progress(n, sources.count, group[n].lastPathComponent) }
            }, onLine: { n, line in
                guard !line.isEmpty, !line.hasPrefix("Retrieving "), !line.hasPrefix("Fetching ") else { return }
                partial.insert(n); problems.append(line)
            })
            for (n, source) in group.enumerated() where !partial.contains(n) {
                let local = staging.appendingPathComponent(source.lastPathComponent, isDirectory: false)
                staged.append(local)
                mapped[local.path] = decisions[source.path]
            }
        }
        var job = TransferJob(kind: .move, sources: staged, destination: destination)
        job.conflict = conflict
        job.decisions = mapped
        let done = TransferRun(job, stopped: context.isCancelled, report: { _ in }).run()
        if done.state == .cancelled { throw TransferRun.Halt.cancelled }
        if case .failed(let message) = done.state { throw Failure(message: message) }
        problems += done.failures.map(\.message)
        if !problems.isEmpty { throw Failure(message: problems.suffix(8).joined(separator: "\n")) }
        return done.moved.map(\.to)
    }

    /// Sends files one by one, so the progress is real and one that fails does
    /// not stop the others.
    static func upload(_ sources: [URL], to server: String, _ folder: String, conflict: TransferJob.Conflict,
                       decisions: [String: TransferJob.Conflict], context: TransferContext) throws {
        let present = Dictionary(try list(server, folder, showHidden: true).items.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        var commands: [String] = [], names: [String] = []
        func put(_ local: URL, _ remote: String) throws {
            commands.append(try "-put -p \(quote(local.path)) \(quote(remote))")
            names.append(local.lastPathComponent)
        }
        for source in sources {
            var name = source.lastPathComponent
            if let old = present[name] {
                switch decisions[source.path] ?? conflict {
                case .skip: continue
                case .newer where Transfers.modified(source) <= old.modified: continue
                case .rename: name = freeName(name, taken: Set(present.keys))
                case .replace, .newer: break
                }
            }
            let target = join(folder, name)
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: source.path, isDirectory: &isDirectory) else { continue }
            guard isDirectory.boolValue else { try put(source, target); continue }
            commands.append(try "-mkdir " + quote(target)); names.append(name)
            let walker = FileManager.default.enumerator(atPath: source.path)
            while let inner = walker?.nextObject() as? String {
                let kind = walker?.fileAttributes?[.type] as? FileAttributeType, name = (inner as NSString).lastPathComponent
                if kind == .typeDirectory { commands.append(try "-mkdir " + quote(target + "/" + inner)); names.append(name) }
                // chisle: links inside a folder are not sent; sftp would send what they point to.
                else if kind == .typeRegular, name != ".DS_Store" { try put(source.appendingPathComponent(inner), target + "/" + inner) }
            }
        }
        guard !commands.isEmpty else { return }
        // chisle: files are written in place, as sftp does; a cancelled upload can
        // leave a partial one. Upload aside and rename if that ever bites.
        let output = try run(server, commands, isCancelled: context.isCancelled, onCommand: { n in
            if names.indices.contains(n) { context.progress(n, names.count, names[n]) }
        })
        // "mkdir" on a folder that is already there is how a merge looks.
        let problems = output.filter { !$0.isEmpty && !($0.hasPrefix("remote mkdir") && $0.hasSuffix("Failure")) }
        if !problems.isEmpty { throw Failure(message: problems.suffix(8).joined(separator: "\n")) }
    }

    /// "file (2).txt", the way local copies are numbered.
    static func freeName(_ name: String, taken: Set<String>) -> String {
        let ext = (name as NSString).pathExtension, stem = (name as NSString).deletingPathExtension
        return (2...).lazy.map { "\(stem) (\($0))" + (ext.isEmpty ? "" : "." + ext) }.first { !taken.contains($0) } ?? name
    }
}

// MARK: - ls -l lines

/// `-rw-r--r--  1 user group  1234 Aug 20 00:15 name`, as bsdtar and sftp print it.
enum Listing {
    struct Entry { let kind: Character; let mode: mode_t; let size: Int64; let modified: Date; let name: String }

    static func parse(_ line: String) -> Entry? {
        let pattern = #/^([-dlbcpsh])([-rwxsStT]{9})\S?\s+\S+\s+\S+\s+\S+\s+(\d+)\s+([A-Z][a-z]{2}\s+\d+\s+[\d:]+) (.+)$/#
        guard let m = line.wholeMatch(of: pattern), let kind = m.1.first, let size = Int64(m.3) else { return nil }
        var mode: mode_t = 0
        for (i, c) in m.2.enumerated() where c != "-" && !c.isUppercase { mode |= 0o400 >> mode_t(i) }
        var name = String(m.5)
        for arrow in [" -> ", " link to "] where kind == (arrow == " -> " ? "l" : "h") {
            if let r = name.range(of: arrow) { name = String(name[..<r.lowerBound]) }
        }
        return Entry(kind: kind, mode: mode | (kind == "d" ? S_IFDIR : S_IFREG), size: size, modified: date(String(m.4)), name: name)
    }

    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = format
        return f
    }
    private static let recent = formatter("yyyy MMM d HH:mm"), old = formatter("MMM d yyyy")

    /// Recent entries come without the year: the last time that date happened.
    static func date(_ text: String, now: Date = Date()) -> Date {
        let t = text.split(separator: " ").joined(separator: " ")
        guard t.contains(":") else { return old.date(from: t) ?? .distantPast }
        let year = Calendar.current.component(.year, from: now)
        guard let d = recent.date(from: "\(year) \(t)") else { return recent.date(from: "\(year - 1) \(t)") ?? .distantPast }
        return d > now.addingTimeInterval(86_400) ? recent.date(from: "\(year - 1) \(t)") ?? d : d
    }
}

// MARK: - Password window

/// ssh asks for a password, a passphrase or a new server's key by starting
/// this same program with the question as its argument. The answer goes
/// straight back to ssh and is kept nowhere.
enum AskPass {
    static let flag = "FE_ASKPASS"

    static func run() -> Never {
        let question = CommandLine.arguments.dropFirst().joined(separator: " ")
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = tr("File Explorer")
        alert.informativeText = question
        let confirm = question.contains("yes/no")
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        if !confirm { alert.accessoryView = field; alert.window.initialFirstResponder = field }
        alert.addButton(withTitle: confirm ? tr("Yes") : tr("OK"))
        alert.addButton(withTitle: confirm ? tr("No") : tr("Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { exit(1) }
        print(confirm ? "yes" : field.stringValue)
        exit(0)
    }
}

// MARK: - In the file list

extension Explorer {
    var remote: (server: String, path: String)? {
        if case .sftp(let server, let path) = tab.location { return (server, path) }
        return nil
    }

    /// Where a paste or a drop goes: the folder on screen, local or remote.
    var transferTarget: URL? { remote.map { SFTP.url($0.server, $0.path) } ?? currentDirectory }

    /// Runs a change on the server behind the waiting card, then lists again.
    func onServer(_ work: @escaping (String) throws -> Void, then finish: (() -> Void)? = nil) {
        guard let server = remote?.server else { return }
        let id = tab.id
        waitingTab = id
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try work(server) }
            DispatchQueue.main.async {
                if self.waitingTab == id { self.waitingTab = nil }
                if case .failure(let error) = result { self.sheet = .error(error.localizedDescription) }
                self.reload()
                if case .success = result { finish?() }
            }
        }
    }

    func openRemote(_ item: FileItem) {
        guard let at = SFTP.parse(item.url) else { return }
        if item.isDirectory { go(to: .sftp(at.server, at.path)); return }
        guard item.isSymlink else { fetchAndOpen(item); return }
        // Only the server knows whether a link leads to a folder.
        DispatchQueue.global(qos: .userInitiated).async {
            let folder = (try? SFTP.run(at.server, ["cd " + SFTP.quote(at.path)])) != nil
            DispatchQueue.main.async { if folder { self.go(to: .sftp(at.server, at.path)) } else { self.fetchAndOpen(item) } }
        }
    }

    private func fetchAndOpen(_ item: FileItem) {
        let scratch = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("winexp-sftp").appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        download([item.url], to: scratch) { NSWorkspace.shared.open(scratch.appendingPathComponent(item.name)) }
    }

    func download(_ sources: [URL], to destination: URL, then finish: (() -> Void)? = nil) {
        resolveConflicts(kind: .copy, sources: sources, in: destination) { policy, decisions in
            TransferQueue.shared.enqueue(kind: .download, sources: sources, to: destination, operation: { context in
                try SFTP.download(sources, to: destination, conflict: policy, decisions: decisions, context: context)
            }) { [weak self] job in
                guard let self else { return }
                if let finish, job.state == .finished { finish(); return }
                self.settle(job)
                self.reload()
            }
        }
    }

    func upload(_ sources: [URL], to target: (server: String, path: String)) {
        guard !sources.contains(where: { SFTP.parse($0) != nil }) else {
            sheet = .error(tr("Copying from one server to another is not supported. Copy to this Mac first."))
            return
        }
        let send: (TransferJob.Conflict, [String: TransferJob.Conflict]) -> Void = { policy, decisions in
            TransferQueue.shared.enqueue(kind: .upload, sources: sources, to: SFTP.url(target.server, target.path), operation: { context in
                try SFTP.upload(sources, to: target.server, target.path, conflict: policy, decisions: decisions, context: context)
                return []
            }) { [weak self] job in
                self?.settle(job)
                self?.reload()
            }
        }
        let names = Set(tab.items.map(\.name)), here = remote
        DispatchQueue.global(qos: .userInitiated).async {
            let taken = here.map { $0 == target } ?? false ? names
                : Set((try? SFTP.list(target.server, target.path, showHidden: true).items.map(\.name)) ?? [])
            let clashes = sources.filter { taken.contains($0.lastPathComponent) }
            DispatchQueue.main.async {
                guard !clashes.isEmpty else { send(.rename, [:]); return }
                self.sheet = .conflicts(ConflictPrompt(kind: .copy, total: sources.count, clashes: clashes,
                                                       destination: SFTP.url(target.server, target.path), resolve: send))
            }
        }
    }

    func remoteMenu(_ items: [FileItem]) -> [MenuEntry] {
        let urls = items.map(\.url), shortcut = { Settings.shared.display(for: $0) }
        var out: [MenuEntry] = []
        if !items.isEmpty {
            out.append(MenuEntry(title: tr("Open"), icon: .openWith, shortcut: "Enter", enabled: items.count == 1) { self.openRemote(items[0]) })
            out.append(MenuEntry(title: tr("Download"), icon: .download) { self.download(urls, to: Places.downloads) })
            out.append(MenuEntry(title: tr("Download to…"), icon: .folderOutline) {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
                panel.prompt = tr("Choose")
                panel.begin { if $0 == .OK, let to = panel.url { self.download(urls, to: to) } }
            })
            out.append(.sep())
            out.append(MenuEntry(title: tr("Copy"), icon: .copy, shortcut: shortcut(.copy)) { self.copySelection() })
        }
        out.append(MenuEntry(title: tr("Paste"), icon: .paste, shortcut: shortcut(.paste), enabled: Clipboard.hasFiles) { self.paste() })
        out.append(MenuEntry(title: tr("Copy as path"), shortcut: shortcut(.copyPath)) { self.copyPath() })
        out.append(.sep())
        out.append(MenuEntry(title: tr("New folder"), icon: .newFolder, shortcut: shortcut(.newFolder)) { self.newFolder() })
        if !items.isEmpty {
            out.append(MenuEntry(title: tr("Rename"), icon: .rename, shortcut: shortcut(.rename), enabled: items.count == 1) { self.beginRename() })
            out.append(MenuEntry(title: tr("Delete permanently"), icon: .delete, shortcut: shortcut(.delete)) { self.deleteSelection(permanent: true) })
        }
        out.append(.sep())
        out.append(MenuEntry(title: tr("Refresh"), icon: .refresh, shortcut: shortcut(.refresh)) { self.refresh() })
        return out
    }
}
