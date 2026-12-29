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

    static func checkSearchSyntax(root: URL) {
        let now = Date()
        func file(_ name: String, _ size: Int64 = 0, _ date: Date = Date(), tags: [String] = []) -> FileItem {
            FileItem(url: URL(fileURLWithPath: "/x/" + name), name: name, isDirectory: false, isPackage: false, isHidden: false,
                     isSymlink: false, size: size, modified: date, created: date, ext: (name as NSString).pathExtension, tags: tags)
        }
        func hit(_ q: String, _ f: FileItem) -> Bool { SearchQuery(q, now: now).matches(f) }
        let photo = file("Vacanza Città 01.jpg", 5 << 20, now.addingTimeInterval(-60), tags: ["Red\n6"])
        check("search words are all required, accents and case aside",
              hit("citta vacanza", photo) && !hit("vacanza roma", photo) && hit("\"vacanza città\"", photo) && !hit("\"citta vacanza\"", photo))
        check("search filters narrow by kind, extension, size, tag and mask",
              hit("kind:image", photo) && !hit("kind:video", photo) && hit("ext:png,jpg", photo) && hit("size:>1mb", photo)
              && !hit("size:<1mb", photo) && hit("size:1mb..10mb", photo) && hit("tag:red", photo) && hit("*.jpg", photo) && !hit("*.png", photo))
        check("search filters exclude with a dash and take expressions",
              !hit("-vacanza", photo) && hit("-roma", photo) && hit("regex:\\d{2}\\.jpg$", photo) && !hit("regex:^\\d", photo))
        let old = file("a.txt", 1, Calendar.current.date(from: DateComponents(year: 2024, month: 3, day: 15, hour: 12))!)
        check("search dates take days, months, years and ranges",
              hit("date:2024", old) && hit("date:2024-03", old) && hit("date:2024-03-15", old) && !hit("date:2024-04", old)
              && hit("date:<2025", old) && !hit("date:>2024", old) && hit("date:2023..2024-06", old) && !hit("date:7d", old) && hit("date:7d", photo))
        check("a filter still being typed narrows nothing", hit("size:", old) && SearchQuery("size:").isEmpty)
        let note = root.appendingPathComponent("search-inside.txt")
        write("la parola Segreta è qui", note)
        defer { try? FileManager.default.removeItem(at: note) }
        if let item = Loader.item(at: note) {
            check("content: reads inside files", SearchQuery("content:segreta").foundInside(item) && !SearchQuery("content:assente").foundInside(item))
        }
    }

    static func checkSearchArrangement(ex: Explorer, root: URL, then done: @escaping () -> Void) {
        let base = root.appendingPathComponent("arranged", isDirectory: true), fm = FileManager.default
        for n in ["needle-1.txt", "needle-2.txt", "needle-a/x.txt", "needle-b/x.txt", "other.txt"] { write("x", base.appendingPathComponent(n)) }
        ex.go(to: base)
        ex.updateSearch("needle")
        // Chosen before anything is found, as when a long search is running.
        ex.sortKey = .name; ex.sortAscending = false; ex.filterKind = "folder"; ex.reload()
        func names() -> [String] { ex.tab.items.map(\.name) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            check("order and filter chosen during a search hold", ex.tab.searching && names() == ["needle-b", "needle-a"])
            ex.selectAll()
            ex.filterKind = "document"; ex.reload()
            check("a filter works on the results, not on the folder", names() == ["needle-2.txt", "needle-1.txt"] && ex.tab.selection.isEmpty)
            ex.filterKind = nil; ex.sortAscending = true; ex.reload()
            check("taking the filter off brings every result back", names() == ["needle-a", "needle-b", "needle-1.txt", "needle-2.txt"])
            try? fm.removeItem(at: base.appendingPathComponent("needle-1.txt"))
            ex.reload()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                check("a deleted file leaves the results", names() == ["needle-a", "needle-b", "needle-2.txt"])
                ex.updateSearch("")
                check("clearing the search shows the folder again", names().contains("other.txt"))
                ex.go(to: root)
                try? fm.removeItem(at: base)
                done()
            }
        }
    }

    static func checkWalker(root: URL) {
        let base = root.appendingPathComponent("walked", isDirectory: true), fm = FileManager.default, lock = NSLock()
        defer { try? fm.removeItem(at: base) }
        for i in 0..<40 { write("x", base.appendingPathComponent("d\(i)/e/f\(i).txt")) }
        write("x", base.appendingPathComponent(".dot/in.txt")); write("x", base.appendingPathComponent("share/in.txt"))
        try? fm.createSymbolicLink(atPath: base.path + "/link", withDestinationPath: "d1")
        func walk(_ showHidden: Bool) -> [String] {
            var names: [String] = []
            let walker = Walker(roots: [base.path], skip: [base.path + "/share"], showHidden: showHidden) { _, name, _ in lock.withLock { names.append(name) } }
            walker.start()
            while !walker.wait(0.2, patience: 5) {}
            return names
        }
        let plain = walk(false), all = walk(true)
        check("the search walk meets everything once, links and shares unopened",
              plain.count == 122 && Set(plain).isSuperset(of: ["share", "link", "f39.txt"]) && !plain.contains("in.txt"))
        check("the search walk enters hidden folders only when they show", all.count == 124 && all.contains("in.txt"))
        func may(_ q: String, _ name: String, folder: Bool = false) -> Bool { SearchQuery(q).mayMatch(name, isDirectory: folder, in: base.path + "/d1/e") }
        check("a name is enough to discard a file", !may("kind:image ext:png x", "x.txt") && !may("kind:image ext:png x", "a.png")
              && may("kind:image ext:png x", "x.png") && may("kind:app", "X.app", folder: true))
        try? Data(count: 5000).write(to: base.appendingPathComponent("d1/e/big.bin"))
        check("size and date are told before reading a file in full", may("size:>4k date:today", "big.bin")
              && !may("size:<4k", "big.bin") && !may("date:<2020", "big.bin") && !may("size:>1k", "missing.bin"))
    }

    static func checkSearchRoots(root: URL) {
        let fm = FileManager.default, base = root.appendingPathComponent("search-roots", isDirectory: true)
        defer { try? fm.removeItem(at: base) }
        write("x", base.appendingPathComponent("outside/deep/found.txt")); write("x", base.appendingPathComponent("here/sub/a.txt"))
        for (link, target) in [("here/out", "../outside"), ("here/in", "sub"), ("here/up", ".."), ("here/file", "sub/a.txt"), ("here-link", "here")] {
            try? fm.createSymbolicLink(atPath: base.path + "/" + link, withDestinationPath: target)
        }
        let real = realpath(base.path, nil).map { p in defer { free(p) }; return String(cString: p) } ?? base.path
        check("a search follows a linked folder and the links right inside it, once",
              Explorer.searchRoots(base.appendingPathComponent("here-link")).map(\.path) == [real + "/here", real + "/outside"])
        Mounts.testVolumes = [.init(path: real + "/outside", source: "//me@nas/Share", isLocal: false, isBrowsable: true)]
        defer { Mounts.testVolumes = [] }
        check("a search does not follow links into a share", Explorer.searchRoots(base.appendingPathComponent("here")).map(\.path) == [real + "/here"])
        let all = Explorer.searchRoots(nil).map(\.path)
        check("a search from This PC covers every local drive, home first and no share",
              all.count > 1 && all.last == "/" && Set(Loader.volumes().map(\.url.path)).isSubset(of: all) && !all.contains(real + "/outside"))
    }

    static func checkArchiveJobs(root: URL) {
        let fm = FileManager.default, base = root.appendingPathComponent("archives")
        defer { try? fm.removeItem(at: base) }
        let folder = base.appendingPathComponent("-odd è")
        write("uno", folder.appendingPathComponent("a.txt")); write("due", folder.appendingPathComponent("sub/b.txt"))
        for format in ArchiveFormat.allCases {
            let target = base.appendingPathComponent("t." + format.ext), out = base.appendingPathComponent("out-" + format.rawValue)
            do {
                try Archives.create([folder], at: target, format: format, level: .best)
                try Archives.unpack(target, entries: [], to: out)
            } catch { check("a \(format.rawValue) archive round-trips: \(error.localizedDescription)", false); continue }
            check("a \(format.rawValue) archive round-trips", read(out.appendingPathComponent("-odd è/sub/b.txt")) == "due")
        }
        check("accented names list correctly", Archives.children(of: base.appendingPathComponent("t.zip"), at: "").map(\.name) == ["-odd è"])
        let locked = base.appendingPathComponent("locked.zip")
        try? Archives.create([folder], at: locked, format: .zip, password: "pàss")
        var asked = false
        do { try Archives.unpack(locked, entries: [], to: base.appendingPathComponent("no")) }
        catch ArchiveError.passwordNeeded { asked = true } catch {}
        check("a protected archive asks for its password", asked)
        asked = false
        do { try Archives.unpack(locked, entries: [], to: base.appendingPathComponent("no2"), password: "wrong") }
        catch ArchiveError.passwordNeeded { asked = true } catch {}
        check("and asks again when it is wrong", asked)
        try? Archives.unpack(locked, entries: [], to: base.appendingPathComponent("yes"), password: "pàss")
        check("and opens with the right one", read(base.appendingPathComponent("yes/-odd è/a.txt")) == "uno")
    }

    static func checkFolderViews(ex: Explorer, root: URL) {
        let standard = ViewLayout.standard, sub = root.appendingPathComponent("subfolder")
        let remembered = Prefs.shared.rememberViews
        defer { Prefs.shared.rememberViews = remembered }
        Prefs.shared.rememberViews = true
        ex.go(to: root); ex.viewMode = .largeIcons; ex.sortKey = .size
        ex.go(to: sub)
        check("another folder keeps the standard view", ex.layout == standard)
        ex.go(to: root)
        check("a folder remembers its own view", ex.viewMode == .largeIcons && ex.sortKey == .size)
        FolderViews.applyToAll(ex.layout)
        ex.go(to: sub)
        check("a view can be applied to every folder", ex.viewMode == .largeIcons)
        FolderViews.applyToAll(standard)
        ex.go(to: root)
        check("and taken back", ex.layout == standard)
        check("columns start from the volume or the home folder",
              ColumnsView.ancestors(of: URL(fileURLWithPath: "/usr/local/bin")).map(\.path) == ["/", "/usr", "/usr/local"]
              && ColumnsView.ancestors(of: URL(fileURLWithPath: "/Volumes/Disk/a")).map(\.path) == ["/Volumes/Disk"]
              && ColumnsView.ancestors(of: Places.downloads).map(\.path) == [Places.home.path])
    }

    static func checkCommands(ex: Explorer) {
        let menus = [MenuBar.file, MenuBar.edit, MenuBar.view, MenuBar.go, MenuBar.tools, MenuBar.window].flatMap { $0 }.compactMap { $0 }
        check("every command is in the menu bar exactly once",
              menus.count == Set(menus).count && Set(menus).union(MenuBar.standard) == Set(Command.allCases))
        let titles = NSApp.mainMenu?.items.map { $0.submenu?.title ?? "" } ?? []
        check("the menu bar has its eight menus", titles.count == 8, "\(titles)")
        var chords: [KeyChord: Command] = [:], clash = ""
        for c in Command.allCases { for k in c.defaultChords { if let o = chords[k] { clash += "\(o)/\(c) " }; chords[k] = c } }
        check("no two commands share a default shortcut", clash.isEmpty, clash)
        check("the palette ranks a phrase above scattered letters",
              (Palette.score("new f", "New folder") ?? 0) > (Palette.score("new f", "Renew a fine") ?? 0) && Palette.score("zq", "New folder") == nil
              && Palette.score("nf", "New folder") != nil)
        let menu = MenuController()
        var ran = ""
        menu.show(id: "t", anchor: .zero, entries: [.head("h"), MenuEntry(title: "a", enabled: false) { ran = "a" },
            MenuEntry(title: "b", submenu: [MenuEntry(title: "c") { ran = "c" }]), MenuEntry(title: "d") { ran = "d" }])
        for code: UInt16 in [125, 124, 36] { _ = MenuKeyboard.shared.handle(code) }
        check("a menu works from the keyboard, submenus included", ran == "c" && menu.open == nil && !MenuKeyboard.shared.handle(125))
    }

    static func checkTabs(root: URL) {
        let ex = Explorer()
        ex.go(to: root)
        for name in ["one", "two", "three"] { ex.openTab(.folder(root.appendingPathComponent(name))) }
        let ids = ex.tabs.map(\.id)
        ex.moveTab(from: 3, to: 1)
        check("a dragged tab moves and stays the active one", ex.tabs.map(\.id) == [ids[0], ids[3], ids[1], ids[2]] && ex.tab.id == ids[3])
        ex.closeOtherTabs(than: 1, rightOnly: true)
        check("closing tabs to the right keeps the others", ex.tabs.map(\.id) == [ids[0], ids[3]])
        ex.closeOtherTabs(than: 1)
        ex.reopenClosedTab()
        check("closing the others can be taken back", ex.tabs.map(\.id) == [ids[3], ids[0]])
    }

    /// A pretend share over a real folder: the test needs no server, and the
    /// blank date proves that nobody looked past the mount point.
    static func checkMounts(root: URL) {
        let fm = FileManager.default
        let base = root.appendingPathComponent("mounts", isDirectory: true)
        let nas = base.appendingPathComponent("NAS", isDirectory: true)
        try? fm.createDirectory(at: nas.appendingPathComponent("deep"), withIntermediateDirectories: true)
        try? fm.createDirectory(at: base.appendingPathComponent("local"), withIntermediateDirectories: true)
        try? fm.createSymbolicLink(atPath: base.path + "/link", withDestinationPath: "NAS/deep")
        fm.createFile(atPath: base.path + "/file.txt", contents: Data("x".utf8))
        let real = realpath(base.path, nil).map { p in defer { free(p) }; return String(cString: p) } ?? base.path

        let before = Loader.contents(of: base, showHidden: false)
        Mounts.testVolumes = [.init(path: real + "/NAS", source: "//me@nas/Share", isLocal: false, isBrowsable: true)]
        defer { Mounts.testVolumes = [] }
        let items = Loader.contents(of: base, showHidden: false)
        check("a folder with a share in it lists the same entries",
              Set(items.map(\.id)) == Set(before.map(\.id)) && items.count == 4 && items.filter(\.isDirectory).count == 2)
        check("the share is listed without being asked anything",
              items.first { $0.name == "NAS" }?.modified == .distantPast && items.first { $0.name == "local" }?.modified != .distantPast)
        check("a path on a share is told from a local one",
              Mounts.isRemote(base.path + "/NAS/deep/x") && Mounts.isRemote(base.path + "/nas") && Mounts.isRemote(base.path + "/local/../NAS")
              && !Mounts.isRemote(base.path + "/local") && !Mounts.isRemote(base.path + "/NASone"))
        check("a link into a share counts as the share",
              Mounts.resolve(base.path + "/link/x").path == real + "/NAS/deep/x" && Mounts.isRemote(base.path + "/link"))
        check("shares are network volumes, not drives",
              RemoteServers.networkVolumes().contains { $0.path == real + "/NAS" } && !Loader.volumes().contains { $0.url.path == real + "/NAS" }
              && NetMount.of(URL(fileURLWithPath: real + "/NAS", isDirectory: true))?.share == "Share")
    }

    static func checkSession(root: URL, then done: @escaping () -> Void) {
        let app = AppState.shared, before = app.open.count
        // A window knows its model only once SwiftUI has laid it out.
        func soon(_ next: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: next) }
        func finish() {
            for w in app.open.dropFirst(before) { w.window.close() }
            SFTP.extraOptions = []
            done()
        }
        SFTP.extraOptions = ["-o", "ProxyCommand=/usr/bin/false"]   // nothing leaves this Mac
        let window = app.openNewWindow(at: .folder(root))
        // On a busy Mac that takes longer than usual.
        func opened(_ tries: Int = 10, then next: @escaping (WindowModel) -> Void) {
            soon {
                if let model = app.model(for: window) { next(model) }
                else if tries > 0 { opened(tries - 1, then: next) }
                else { check("a window opens", false); finish() }
            }
        }
        opened { model in
            model.left.openTab(.folder(root.appendingPathComponent("subfolder")))
            model.left.openTab(.sftp("me@host:22", "/srv"))
            window.setFrame(NSRect(x: 60, y: 60, width: 1010, height: 640), display: false)
            let size = window.frame.size, tabs = model.left.tabs.map(\.location), data = Session.snapshot()
            window.close()
            let reopened = data.map(Session.reopen) ?? false
            soon {
                let back = app.open.first { $0.model.left.tabs.map(\.location) == tabs }
                check("windows come back with their tabs and size", reopened && back?.window.frame.size == size,
                      "\(app.open.map { $0.model.left.tabs.map(\.location) })")
                check("a damaged session is ignored", !Session.reopen(Data("{".utf8)))
                finish()
            }
        }
    }

    static func checkNewFiles(root: URL) {
        for (ext, part) in [("docx", "word/document.xml"), ("xlsx", "xl/worksheets/sheet1.xml")] {
            let url = root.appendingPathComponent("blank." + ext)
            try? NewFiles.blank(ext).write(to: url)
            defer { try? FileManager.default.removeItem(at: url) }
            let names = Subprocess.run(["/usr/bin/bsdtar", "-tf", url.path]).output
            check("a new \(ext) is a real document", names.contains(part) && names.contains("[Content_Types].xml"))
        }
        let rtf = try? NSAttributedString(data: NewFiles.blank("rtf"), options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
        check("a new rtf is a real document", rtf != nil)

        let dir = root.appendingPathComponent("rights"), file = dir.appendingPathComponent("s/f.txt")
        write("x", file); chmod(file.path, 0o644)
        defer { try? FileManager.default.removeItem(at: dir) }
        let refused = Permissions.apply(0o750, inside: dir)
        check("rights applied inside a folder do not make documents executable",
              refused == 0 && Loader.fileMode(file) & 0o777 == 0o640 && Loader.fileMode(file.deletingLastPathComponent()) & 0o777 == 0o750)
    }

    /// SFTP against a real server: the system's sshd, on a local port, with keys
    /// made on the spot. The user's own ssh setup is left out of it entirely.
    static func checkSFTP(root: URL) {
        check("server addresses are read, and options in disguise refused",
              SFTP.location(from: "sftp://me@host.example:2222/srv/a b".replacingOccurrences(of: " ", with: "%20")) == .sftp("me@host.example:2222", "/srv/a b")
              && SFTP.location(from: "sftp://host") == .sftp("host", "")
              && SFTP.destination("-oProxyCommand=x") == nil && SFTP.destination("a@-x") == nil
              && SFTP.location(from: "smb://host/x") == nil)
        check("a name that could end the command is refused", (try? SFTP.quote("a\n!touch x")) == nil)
        let now = ISO8601DateFormatter().date(from: "2026-03-10T12:00:00Z")!
        check("a listing date without the year is the last one that happened",
              Calendar.current.component(.year, from: Listing.date("Dec 25 18:41", now: now)) == 2025
              && Calendar.current.component(.year, from: Listing.date("Mar  9 08:00", now: now)) == 2026)

        let fm = FileManager.default
        let base = root.resolvingSymlinksInPath().appendingPathComponent("sftp"), far = base.appendingPathComponent("far"), near = base.appendingPathComponent("near")
        write("remote", far.appendingPathComponent("st*r [1]/x*.txt")); write("no", far.appendingPathComponent("st*r [1]/xy.txt"))
        write("quoted", far.appendingPathComponent("we\"ird\\è.txt")); write("other", far.appendingPathComponent("other.txt"))
        write("local", near.appendingPathComponent("up/sub/new.txt")); write("mine", near.appendingPathComponent("other.txt"))
        defer { try? fm.removeItem(at: base) }
        for key in ["host", "user"] { shell("/usr/bin/ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", base.appendingPathComponent(key).path) }
        let port = 20_000 + Int(getpid()) % 20_000
        write("""
        Port \(port)
        ListenAddress 127.0.0.1
        HostKey "\(base.path)/host"
        AuthorizedKeysFile "\(base.path)/user.pub"
        PidFile "\(base.path)/pid"
        UsePAM no
        StrictModes no
        PasswordAuthentication no
        Subsystem sftp internal-sftp
        """, base.appendingPathComponent("config"))
        shell("/usr/sbin/sshd", "-f", base.path + "/config", "-E", base.path + "/log")
        for _ in 0..<30 where !fm.fileExists(atPath: base.path + "/pid") { usleep(100_000) }
        guard let pid = read(base.appendingPathComponent("pid")).flatMap({ pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) }) else {
            check("a local ssh server starts for the test", false, read(base.appendingPathComponent("log")) ?? "")
            return
        }
        SFTP.extraOptions = ["-F", "/dev/null", "-i", base.path + "/user", "-o", "IdentitiesOnly=yes", "-o", "IdentityAgent=none",
                             "-o", "UserKnownHostsFile=\"\(base.path)/known\"", "-o", "StrictHostKeyChecking=accept-new"]
        defer { SFTP.disconnectAll(); SFTP.extraOptions = []; kill(pid, SIGTERM) }
        let server = "127.0.0.1:\(port)", idle = TransferContext(isCancelled: { false }, progress: { _, _, _ in })
        func names(_ url: URL) -> [String] { ((try? fm.contentsOfDirectory(atPath: url.path)) ?? []).sorted() }
        do {
            let items = try SFTP.list(server, far.path, showHidden: false).items
            let odd = items.first { $0.name.hasPrefix("we") }
            check("a server folder lists with sizes, dates and odd names",
                  items.count == 3 && odd?.name == "we\"ird\\è.txt" && odd?.size == 6 && abs(odd?.modified.timeIntervalSinceNow ?? 999) < 120
                  && items.contains { $0.name == "st*r [1]" && $0.isDirectory }, "\(items.map(\.name))")

            write("old", near.appendingPathComponent("got/other.txt"))
            let into = near.appendingPathComponent("got")
            _ = try SFTP.download(items.map(\.url), to: into, conflict: .rename, decisions: [:], context: idle)
            check("a download keeps names and never overwrites unasked",
                  names(into).count == 4 && read(into.appendingPathComponent("other.txt")) == "old"
                  && read(into.appendingPathComponent("st*r [1]/x*.txt")) == "remote" && read(into.appendingPathComponent("we\"ird\\è.txt")) == "quoted",
                  "\(names(into))")

            let missing = try? SFTP.download([SFTP.url(server, far.path + "/nope"), SFTP.url(server, far.path + "/other.txt")],
                                             to: near.appendingPathComponent("half"), conflict: .rename, decisions: [:], context: idle)
            check("a file that cannot be fetched is reported, the others still arrive",
                  missing == nil && names(near.appendingPathComponent("half")) == ["other.txt"])

            let sources = ["up", "other.txt"].map(near.appendingPathComponent)
            try SFTP.upload(sources, to: server, far.path, conflict: .rename, decisions: [:], context: idle)
            check("an upload sends folders and never overwrites unasked",
                  read(far.appendingPathComponent("up/sub/new.txt")) == "local" && read(far.appendingPathComponent("other.txt")) == "other"
                  && read(far.appendingPathComponent("other (2).txt")) == "mine", "\(names(far))")
            write("again", near.appendingPathComponent("up/sub/new.txt"))
            try SFTP.upload(sources, to: server, far.path, conflict: .replace, decisions: [sources[1].path: .skip], context: idle)
            check("uploading again merges, following each choice",
                  read(far.appendingPathComponent("up/sub/new.txt")) == "again" && read(far.appendingPathComponent("other.txt")) == "other")

            shell("/bin/ln", "-s", near.path, far.path + "/up/link")
            let gone = try SFTP.list(server, far.path, showHidden: true).items.filter { ["up", "st*r [1]"].contains($0.name) }
            try SFTP.delete(server, gone)
            check("deleting on a server empties folders and leaves link targets alone",
                  names(far) == ["other (2).txt", "other.txt", "we\"ird\\è.txt"] && fm.fileExists(atPath: sources[0].path), "\(names(far))")
        } catch { check("a local ssh server answers", false, error.localizedDescription) }
        check("a folder that is not there is an error, not an empty one", (try? SFTP.list(server, far.path + "/nope", showHidden: true)) == nil)
    }
}
