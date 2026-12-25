import AppKit

/// Self-test, continued: the copy engine, undo, dialogs and listings.
extension SelfTest {
    private static func write(_ text: String, _ url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: url)
    }
    private static func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

    @discardableResult
    private static func shell(_ args: String...) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: args[0])
        p.arguments = Array(args.dropFirst())
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }

    private static func transfer(_ kind: TransferJob.Kind, _ sources: [URL], _ to: URL,
                                 _ conflict: TransferJob.Conflict = .rename,
                                 stopped: @escaping () -> Bool = { false }) -> TransferJob {
        var job = TransferJob(kind: kind, sources: sources, destination: to)
        job.conflict = conflict
        return TransferRun(job, stopped: stopped, report: { _ in }).run()
    }

    static func checkEngine(root: URL) {
        let fm = FileManager.default
        let base = root.appendingPathComponent("engine")
        defer { try? fm.removeItem(at: base) }

        // Merge: same-named folders join, files inside follow the policy.
        let a = base.appendingPathComponent("a/pack"), b = base.appendingPathComponent("b"), old = b.appendingPathComponent("pack")
        write("new", a.appendingPathComponent("same.txt")); write("extra", a.appendingPathComponent("sub/added.txt"))
        write("old", old.appendingPathComponent("same.txt")); write("mine", old.appendingPathComponent("kept.txt"))
        let skipped = transfer(.copy, [a], b, .skip)
        check("skip merges a folder without touching the files it has",
              skipped.state == .finished && read(old.appendingPathComponent("same.txt")) == "old"
              && read(old.appendingPathComponent("sub/added.txt")) == "extra")
        try? fm.removeItem(at: old.appendingPathComponent("sub"))
        let merged = transfer(.copy, [a], b, .replace)
        check("replace merges a folder and keeps what only the destination had",
              merged.state == .finished && read(old.appendingPathComponent("same.txt")) == "new"
              && read(old.appendingPathComponent("kept.txt")) == "mine"
              && read(old.appendingPathComponent("sub/added.txt")) == "extra")
        let undone = UndoAction(merged)?.invert()
        check("undoing a replace brings the old file back",
              undone?.failures == 0 && read(old.appendingPathComponent("same.txt")) == "old"
              && !Transfers.exists(old.appendingPathComponent("sub/added.txt")))
        let redone = undone?.inverse?.invert()
        check("and redo applies it again",
              redone?.failures == 0 && read(old.appendingPathComponent("same.txt")) == "new"
              && read(old.appendingPathComponent("sub/added.txt")) == "extra")
        write("older", a.appendingPathComponent("same.txt"))
        try? fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1000)],
                              ofItemAtPath: a.appendingPathComponent("same.txt").path)
        _ = transfer(.copy, [a.appendingPathComponent("same.txt")], old, .newer)
        check("replace-if-newer leaves a newer file alone", read(old.appendingPathComponent("same.txt")) == "new")
        let joined = transfer(.move, [a], b, .replace)
        check("moving a folder onto its namesake merges and removes the source",
              joined.state == .finished && !Transfers.exists(a) && read(old.appendingPathComponent("same.txt")) == "older")
        _ = UndoAction(joined)?.invert()
        check("undoing a merged move rebuilds the source folder",
              read(a.appendingPathComponent("same.txt")) == "older" && read(old.appendingPathComponent("kept.txt")) == "mine")

        // Cancelling mid-way leaves no partial copy behind.
        var calls = 0
        let stopped = transfer(.copy, [a], base.appendingPathComponent("a"), stopped: { calls += 1; return calls > 4 })
        check("a cancelled copy leaves nothing half done",
              stopped.state == .cancelled && !Transfers.exists(base.appendingPathComponent("a/pack - Copy")))

        // One unreadable file does not take the rest of the folder down.
        let locked = a.appendingPathComponent("locked.txt")
        write("x", locked); chmod(locked.path, 0)
        let partial = transfer(.copy, [a], base.appendingPathComponent("c-missing/..").standardizedFileURL)
        check("an unreadable file is reported, the others are copied",
              partial.failures.map(\.source.lastPathComponent) == ["locked.txt"]
              && Transfers.exists(base.appendingPathComponent("pack/same.txt")))

        // Another volume: a small disk image.
        let image = base.appendingPathComponent("disk.dmg").path, disk = base.appendingPathComponent("disk")
        guard shell("/usr/bin/hdiutil", "create", "-size", "12m", "-fs", "HFS+", "-volname", "fetest", "-quiet", image) == 0,
              shell("/usr/bin/hdiutil", "attach", image, "-nobrowse", "-quiet", "-mountpoint", disk.path) == 0
        else { check("a scratch volume mounts", false); return }
        defer { shell("/usr/bin/hdiutil", "detach", disk.path, "-force", "-quiet") }

        let script = base.appendingPathComponent("tools/run.sh")
        write("#!/bin/sh", script); chmod(script.path, 0o755)
        Tags.write(["Red\n6"], to: script)
        let past = Date(timeIntervalSince1970: 1_000_000_000)
        try? fm.setAttributes([.modificationDate: past, .creationDate: past], ofItemAtPath: script.path)
        let dangling = base.appendingPathComponent("tools/dangling")
        symlink("nowhere", dangling.path)
        symlink("..", base.appendingPathComponent("tools/loop").path)
        let copied = transfer(.copy, [base.appendingPathComponent("tools")], disk)
        let landed = disk.appendingPathComponent("tools/run.sh")
        let attributes = try? fm.attributesOfItem(atPath: landed.path)
        check("a copy to another volume keeps permissions, tags and dates",
              copied.state == .finished && fm.isExecutableFile(atPath: landed.path) && Tags.read(landed) == ["Red\n6"]
              && attributes?[.modificationDate] as? Date == past && attributes?[.creationDate] as? Date == past)
        check("links are copied as links",
              (try? fm.destinationOfSymbolicLink(atPath: disk.appendingPathComponent("tools/loop").path)) == "..")
        let moved = transfer(.move, [dangling], disk)
        check("moving a broken link does not lose it",
              moved.state == .finished && !Transfers.exists(dangling)
              && Transfers.exists(disk.appendingPathComponent("dangling")))

        try? fm.moveItem(at: locked, to: base.appendingPathComponent("tools/locked.txt"))
        let kept = transfer(.move, [base.appendingPathComponent("tools")], disk, .rename)
        check("a move that could not copy everything keeps the original",
              kept.failures.count == 1 && Transfers.exists(script) && kept.moved.isEmpty)

        let big = base.appendingPathComponent("big.bin")
        fm.createFile(atPath: big.path, contents: Data(count: 40 << 20))
        let refused = transfer(.copy, [big], disk)
        check("a copy that does not fit is refused up front",
              refused.failures.count == 1 && !Transfers.exists(disk.appendingPathComponent("big.bin")))
        check("a full disk is an error, not a crash",
              Transfers.isFatal(Transfers.posix(ENOSPC)) && !Transfers.isFatal(Transfers.posix(EACCES)))
        chmod(base.appendingPathComponent("tools/locked.txt").path, 0o600)

        // A folder that cannot be read says so instead of looking empty.
        let secret = base.appendingPathComponent("secret")
        try? fm.createDirectory(at: secret, withIntermediateDirectories: true); chmod(secret.path, 0)
        check("a folder without permission is told apart from an empty one",
              LoadIssue.check(secret) == .denied && LoadIssue.check(base) == nil
              && LoadIssue.check(base.appendingPathComponent("gone")) == .missing)
        chmod(secret.path, 0o700)
    }

    static func checkDialogKeys(ex: Explorer, root: URL) {
        ex.go(to: root)
        ex.selectAll()
        let before = ex.tab.selection
        ex.sheet = .error("test")
        for code: UInt16 in [36, 117, 125, 49] {
            if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                        context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code) {
                _ = Keys.handle(e, ex: ex, editingText: false)
            }
        }
        check("keys pressed over a dialog never reach the files behind it",
              ex.tab.selection == before && ex.currentDirectory?.path == root.path && !QuickLook.shared.isVisible
              && FileManager.default.fileExists(atPath: root.appendingPathComponent("alpha.txt").path))
        ex.sheet = nil
        ex.selectNone()

        ex.go(to: root.appendingPathComponent("subfolder"))
        ex.up()
        check("going up leaves the folder we came from selected", ex.selectedItems.map(\.name) == ["subfolder"])
    }
}
