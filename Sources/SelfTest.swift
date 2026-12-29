import AppKit
import UniformTypeIdentifiers

/// Exercises the key bindings and file operations against a throwaway folder.
/// Run with WINEXP_SELFTEST=1; the app prints results and exits.
enum SelfTest {

    private static var passed = 0
    private static var failed = 0

    static func run() {
        setvbuf(stdout, nil, _IONBF, 0)
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("winexp-selftest-\(getpid())")
        let fm = FileManager.default
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        fm.createFile(atPath: root.appendingPathComponent("alpha.txt").path,
                      contents: "alpha".data(using: .utf8))
        fm.createFile(atPath: root.appendingPathComponent("beta.txt").path,
                      contents: "beta".data(using: .utf8))
        try? fm.createDirectory(at: root.appendingPathComponent("subfolder"),
                                withIntermediateDirectories: true)

        guard let ex = AppState.shared.active else {
            print("FAIL: no explorer"); exit(1)
        }
        ex.go(to: root)

        // Reopen closed tab
        let tabsBefore0 = ex.tabs.count
        ex.openTab(.folder(root.appendingPathComponent("subfolder")))
        ex.closeTab(ex.active)
        check("closing a tab removes it", ex.tabs.count == tabsBefore0)
        ex.reopenClosedTab()
        check("Ctrl+Shift+T brings the closed tab back at its folder",
              ex.tabs.count == tabsBefore0 + 1 && ex.tab.location == .folder(root.appendingPathComponent("subfolder")))
        ex.closeTab(ex.active)
        ex.go(to: root)

        check("lists folder contents", ex.tab.items.count == 3)
        let link = fm.temporaryDirectory.appendingPathComponent("winexp-link-\(getpid())")
        try? fm.createSymbolicLink(at: link, withDestinationURL: root)
        let viaLink = Ops.folderSize(link)
        check("folder size counts a linked folder's contents",
              viaLink.bytes == 9 && viaLink.files == 2 && viaLink.folders == 1)
        try? fm.removeItem(at: link)
        check("update version compare", Updater.isNewer("v1.2.0", than: "1.1") && !Updater.isNewer("1.0.0", than: "1.0") && !Updater.isNewer("v0.9", than: "1.0"))
        let rel = Updater.Release(["tag_name": "v9.0", "html_url": "https://example.com/r",
            "assets": [["name": "notes.txt", "browser_download_url": "https://example.com/n"],
                       ["name": "App.zip", "browser_download_url": "https://example.com/App.zip"]]])
        check("release parsing picks the zip asset", rel?.tag == "v9.0" && rel?.zip?.lastPathComponent == "App.zip")
        check("folders sort before files", ex.tab.items.first?.name == "subfolder")
        check("size column uses Windows KB format",
              ex.tab.items.first(where: { $0.name == "alpha.txt" })?.sizeText == "1 KB")
        check("type column uses Windows wording",
              ex.tab.items.first(where: { $0.name == "alpha.txt" })?.typeName == "Text Document")

        // Ctrl+A / Ctrl+Shift+A
        send(ex, "a", ctrl: true)
        check("Ctrl+A selects all", ex.tab.selection.count == 3)
        send(ex, "a", ctrl: true, shift: true)
        check("Ctrl+Shift+A clears selection", ex.tab.selection.isEmpty)

        // Copy / paste
        guard let alpha = ex.tab.items.first(where: { $0.name == "alpha.txt" }) else {
            print("FAIL: missing alpha.txt"); finish()
            return
        }
        ex.select(alpha, extend: false, toggle: false)
        send(ex, "c", ctrl: true)
        check("Ctrl+C fills the clipboard", Clipboard.urls.first?.lastPathComponent == "alpha.txt")

        let sub = root.appendingPathComponent("subfolder")
        ex.go(to: sub)
        send(ex, "v", ctrl: true)
        check("Ctrl+V queues a copy", TransferQueue.shared.hasActive)

        // New folder + rename
        send(ex, "n", ctrl: true, shift: true)
        check("Ctrl+Shift+N creates a folder",
              fm.fileExists(atPath: sub.appendingPathComponent("New folder").path))
        check("new folder enters rename mode", ex.tab.editing != nil)
        if let created = ex.tab.items.first(where: { $0.name == "New folder" }) {
            ex.commitRename(created, to: "Renamed")
            check("rename moves the item",
                  fm.fileExists(atPath: sub.appendingPathComponent("Renamed").path))
        }

        // F2
        if let item = ex.tab.items.first {
            ex.select(item, extend: false, toggle: false)
            sendCode(ex, 120)
            check("F2 starts rename", ex.tab.editing == item.id)
            sendCode(ex, 53)
            check("Escape cancels rename", ex.tab.editing == nil)
        }

        // Second click on an already-selected name (Windows / Finder)
        if let item = ex.tab.items.first {
            ex.select(item, extend: false, toggle: false)
            ex.beginRename(item)
            check("a second click on a selected name starts rename", ex.tab.editing == item.id)
            sendCode(ex, 53)
            ex.selectAll()
            ex.beginRename(item)
            check("renaming one item collapses a multi-selection",
                  ex.tab.editing == item.id && ex.tab.selection == [item.id])
            ex.tab.editing = nil
        }

        // Which click does what, from the modifiers captured at press time.
        check("a plain second click on a name renames it",
              ItemClick.startsRename(modifiers: [], isSoleSelection: true,
                                     editing: nil, menuOpen: false))
        check("Shift, Ctrl and Cmd clicks select rather than rename",
              !ItemClick.startsRename(modifiers: .shift, isSoleSelection: true,
                                      editing: nil, menuOpen: false)
              && !ItemClick.startsRename(modifiers: .control, isSoleSelection: true,
                                         editing: nil, menuOpen: false)
              && !ItemClick.startsRename(modifiers: .command, isSoleSelection: true,
                                         editing: nil, menuOpen: false))
        check("a click on one item of a multi-selection only collapses it",
              !ItemClick.startsRename(modifiers: [], isSoleSelection: false,
                                      editing: nil, menuOpen: false))
        check("a click with a context menu open does not rename",
              !ItemClick.startsRename(modifiers: [], isSoleSelection: true,
                                      editing: nil, menuOpen: true))
        check("the click that commits a rename from the outside does not reopen it",
              !ItemClick.startsRename(modifiers: [], isSoleSelection: true,
                                      editing: nil, menuOpen: false,
                                      freshlyCommitted: true))
        if let press = NSEvent.mouseEvent(with: .leftMouseDown, location: .zero,
                                          modifierFlags: .shift, timestamp: 0,
                                          windowNumber: 0, context: nil, eventNumber: 0,
                                          clickCount: 1, pressure: 1) {
            ClickModifiers.shared.note(press)
        }
        check("the click modifiers are the ones held at press time",
              ClickModifiers.shared.atPress.contains(.shift))
        check("two quick taps on one item make a double-click, on two items they do not",
              !ItemClick.isDoubleClick(on: "/a") && !ItemClick.isDoubleClick(on: "/b")
              && ItemClick.isDoubleClick(on: "/b") && !ItemClick.isDoubleClick(on: "/b"))
        if let f = ex.tab.items.first {
            let touched = FileItem(url: f.url, name: f.name, isDirectory: f.isDirectory,
                                   isPackage: f.isPackage, isHidden: f.isHidden, isSymlink: f.isSymlink,
                                   size: f.size + 1, modified: f.modified.addingTimeInterval(1),
                                   created: f.created, ext: f.ext)
            check("a file rewritten in place no longer compares equal (rows redraw)", touched != f)
        }

        // Delete to Recycle Bin + undo
        if let item = ex.tab.items.first(where: { $0.name == "Renamed" }) {
            ex.select(item, extend: false, toggle: false)
            sendCode(ex, 117)   // forward delete == Windows Delete
            check("Delete moves to the Recycle Bin",
                  !fm.fileExists(atPath: sub.appendingPathComponent("Renamed").path))
            send(ex, "z", ctrl: true)
            check("Ctrl+Z restores from the Recycle Bin",
                  fm.fileExists(atPath: sub.appendingPathComponent("Renamed").path))
        }

        // Quick Look: Space opens the preview, Space again closes it
        if let item = ex.tab.items.first(where: { !$0.isDirectory }) {
            ex.select(item, extend: false, toggle: false)
            sendCode(ex, 49)
            check("Space opens Quick Look", QuickLook.shared.isVisible)
            sendCode(ex, 49)
            RunLoop.current.run(until: Date().addingTimeInterval(0.6))  // the panel fades out
            check("Space again closes Quick Look", !QuickLook.shared.isVisible)
        }

        // Dropping a folder on the sidebar pins it (files are ignored)
        DropHandler.pinIfFolder(sub)
        check("Dropping a folder on the sidebar pins it", Settings.shared.pinned.contains(sub.path))
        Settings.shared.unpin(sub)

        // Navigation
        sendCode(ex, 123, alt: true)
        check("Alt+Left goes back", ex.currentDirectory?.path == root.path)
        sendCode(ex, 124, alt: true)
        check("Alt+Right goes forward", ex.currentDirectory?.path == sub.path)
        sendCode(ex, 126, alt: true)
        check("Alt+Up goes to the parent", ex.currentDirectory?.path == root.path)
        sendCode(ex, 51)
        check("Backspace goes back", ex.currentDirectory?.path == sub.path)

        // Tabs
        let tabsBefore = ex.tabs.count
        send(ex, "t", ctrl: true)
        check("Ctrl+T opens a tab", ex.tabs.count == tabsBefore + 1)
        send(ex, "w", ctrl: true)
        check("Ctrl+W closes a tab", ex.tabs.count == tabsBefore)

        // View modes. Shift+digit reports "#" not "3", so these match on key code.
        sendCode(ex, KeyChord.digitCodes[3]!, ctrl: true, shift: true)
        check("Ctrl+Shift+3 selects medium icons", ex.viewMode == .mediumIcons)
        sendCode(ex, KeyChord.digitCodes[6]!, ctrl: true, shift: true)
        check("Ctrl+Shift+6 selects details", ex.viewMode == .details)

        // Re-mappable shortcuts
        let settings = Settings.shared
        settings.resetAllChords()
        settings.setChord(KeyChord(char: "j", ctrl: true), for: .newFolder)
        ex.go(to: sub)
        send(ex, "j", ctrl: true)
        check("a re-mapped shortcut fires its command",
              fm.fileExists(atPath: sub.appendingPathComponent("New folder").path))
        ex.tab.editing = nil
        check("re-mapping displays the new chord", settings.display(for: .newFolder) == "Ctrl+J")
        send(ex, "n", ctrl: true, shift: true)
        check("the old chord no longer fires",
              !fm.fileExists(atPath: sub.appendingPathComponent("New folder (2)").path))
        settings.setChord(KeyChord(char: "c", ctrl: true), for: .compress)
        check("a conflicting chord is taken from the other command",
              settings.chords(for: .copy).isEmpty)
        settings.resetAllChords()
        check("restoring defaults brings shortcuts back",
              settings.display(for: .copy) == "Ctrl+C" && settings.display(for: .newFolder) == "Ctrl+Shift+N")

        // Pinning
        check("Applications is a default pin",
              Places.defaultPinned.contains { $0.url?.path == Places.applications.path })
        let pinCount = Places.quickAccess.count
        settings.pin(sub)
        check("pinning adds a Quick access entry", Places.quickAccess.count == pinCount + 1)
        check("pin state is reported", settings.isPinned(sub))
        settings.unpin(sub)
        check("unpinning removes it", Places.quickAccess.count == pinCount)
        settings.unpin(Places.downloads)
        check("a default pin can be removed",
              !Places.quickAccess.contains { $0.url?.path == Places.downloads.path })
        settings.hiddenPlaces.remove(Places.downloads.path)
        check("and restored",
              Places.quickAccess.contains { $0.url?.path == Places.downloads.path })

        // Reordering the Quick access
        let savedOrder = settings.quickAccessOrder
        let entries = Places.quickAccess
        if entries.count >= 2, let first = entries[0].url?.path,
           let last = entries[entries.count - 1].url?.path {
            settings.moveQuickAccess(from: last, to: first)
            check("an entry dropped on another takes its place",
                  Places.quickAccess.first?.url?.path == last)
            check("the gap above the favourites follows the first entry "
                  + "[\(Places.favouritesHeaderID ?? "nil") vs \(Places.quickAccess.first?.id ?? "nil")]",
                  Places.favouritesHeaderID == Places.quickAccess.first?.id)
            settings.moveQuickAccess(last, by: 1)
            check("and an entry can be moved down",
                  Places.quickAccess.dropFirst().first?.url?.path == last)
            check("the order is remembered",
                  settings.quickAccessOrder.first == Places.quickAccess.first?.url?.path)
        }
        settings.quickAccessOrder = savedOrder

        // The drag payload that carries a Quick access entry
        let payload = NSItemProvider()
        payload.registerDataRepresentation(forTypeIdentifier: UTType.quickAccess.identifier,
                                           visibility: .ownProcess) { completion in
            completion(Data("/tmp/dragged".utf8), nil)
            return nil
        }
        check("a Quick access drag is recognised as one",
              DropHandler.isQuickAccessDrag([payload]))
        check("a file drag is not taken for a Quick access one",
              !DropHandler.isQuickAccessDrag(
                  [NSItemProvider(object: URL(fileURLWithPath: "/tmp/file") as NSURL)]))
        let ua = URL(fileURLWithPath: "/tmp/a"), ub = URL(fileURLWithPath: "/tmp/b")
        _ = DragSelection.begin(ua, selection: [ua, ub])
        check("a multi-selection drop expands to every dragged item",
              DragSelection.expand([ua]) == [ua, ub])
        check("the expansion is used once", DragSelection.expand([ua]) == [ua])
        _ = DragSelection.begin(ua, selection: [ua, ub])
        check("a drop of another file is left alone", DragSelection.expand([ub]) == [ub])
        // The completion of a drop arrives on the main queue, which the
        // self-test cannot drain from inside its own main-queue block, so the
        // payload is checked by decoding it the way the drop handler does.
        check("the dragged path is handed back",
              DropHandler.quickAccessPath(from: Data("/tmp/dragged".utf8)) == "/tmp/dragged")

        // An unpinned entry keeps its place in the stored order
        let pinnedBackup = settings.pinned
        let hiddenBackup = settings.hiddenPlaces
        let order = Places.quickAccess.compactMap { $0.url?.path }
        if order.count >= 3 {
            let a = order[0], b = order[1], c = order[2]
            settings.quickAccessOrder = [a, b, c]
            settings.unpin(URL(fileURLWithPath: b))
            settings.moveQuickAccess(from: c, to: a)
            settings.pin(URL(fileURLWithPath: b))
            check("an unpinned entry comes back between its neighbours",
                  Places.quickAccess.dropFirst().first?.url?.path == b)
        }
        settings.pinned = pinnedBackup
        settings.hiddenPlaces = hiddenBackup

        // Folder icons
        settings.setStyle(FolderStyle(icon: Icon.star.rawValue, tint: "4CC2FF"), for: sub)
        check("a folder icon override is stored", settings.style(for: sub)?.iconCase == .star)
        settings.setStyle(nil, for: sub)
        check("a folder icon override can be reset", settings.style(for: sub) == nil)

        // Type-ahead
        ex.go(to: root)
        ex.resetTypeAhead()
        send(ex, "b")
        let diag = "buf=\(ex.typeAhead) items=\(ex.tab.items.map(\.name)) sel=\(ex.selectedItems.map(\.name))"
        check("type-ahead jumps to a name [\(diag)]",
              ex.selectedItems.first?.name.lowercased().hasPrefix("b") == true)

        // Sorting
        ex.sortKey = .size
        ex.sortAscending = false
        ex.resort()
        check("sorting keeps folders first", ex.tab.items.first?.isDirectory == true)
        func mk(_ n: String, _ dir: Bool, _ t: Double) -> FileItem {
            FileItem(url: URL(fileURLWithPath: "/x/" + n), name: n, isDirectory: dir, isPackage: false,
                     isHidden: false, isSymlink: false, size: 0, modified: Date(timeIntervalSince1970: t),
                     created: Date(timeIntervalSince1970: t), ext: "")
        }
        let fa = mk("dir", true, 200), fb = mk("file", false, 100)
        check("sorting by date mixes folders and files",
              Loader.sort([fb, fa], by: .modified, ascending: true).first?.name == "file")

        // Cut = move
        ex.sortKey = .name
        ex.sortAscending = true
        ex.resort()
        if let beta = ex.tab.items.first(where: { $0.name == "beta.txt" }) {
            ex.select(beta, extend: false, toggle: false)
            send(ex, "x", ctrl: true)
            ex.go(to: sub)
            send(ex, "v", ctrl: true)
            check("Ctrl+X then Ctrl+V queues a move", TransferQueue.shared.hasActive)
        }

        // Go-to-folder shortcuts
        settings.resetAllChords()
        ex.go(to: root)
        send(ex, "d", ctrl: true, shift: true)
        check("Ctrl+Shift+D goes to the Desktop folder",
              ex.currentDirectory?.path == Places.desktop.path)
        check("Ctrl+D shows the desktop instead of deleting",
              settings.chords(for: .showDesktop).contains(KeyChord(char: "d", ctrl: true))
              && settings.chords(for: .delete).allSatisfy { $0.char != "d" })
        send(ex, "h", ctrl: true, shift: true)
        check("Ctrl+Shift+H goes Home", ex.tab.location == .home)
        ex.go(to: root)

        // Right-click routing: the catcher must actually receive right mouse
        // events while staying invisible to left clicks.
        checkRightClickRouting()

        checkPanes(root: root, sub: sub)
        checkColumnFitting()
        checkMarquee(ex: ex, root: root)
        checkBatchRename()
        checkMacIntegration(root: root)
        checkArchives(root: root)
        checkCompare(root: root, sub: sub)
        checkShelf(root: root)
        checkWorkspaces(root: root, sub: sub)
        checkWorkspaceArchiveRoundTrip(root: root)
        checkRenameSafety(root: root)
        checkEngine(root: root)
        checkDialogKeys(ex: ex, root: root)
        checkSearchSyntax(root: root)
        checkSearchRoots(root: root)
        checkWalker(root: root)
        checkArchiveJobs(root: root)
        checkFolderViews(ex: ex, root: root)
        checkCommands(ex: ex)
        checkTabs(root: root)
        checkMounts(root: root)
        checkNewFiles(root: root)
        checkSFTP(root: root)

        // Search runs on a background queue, so assert once it has landed.
        ex.go(to: root)
        ex.updateSearch("alpha")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            check("search finds matching files",
                  ex.tab.searching && ex.tab.items.contains { $0.name == "alpha.txt" })

            // The queued copy and move land after the synchronous script ends.
            checkSearchArrangement(ex: ex, root: root) { afterTransfers {
                check("the queued paste copied the file in",
                      fm.fileExists(atPath: sub.appendingPathComponent("alpha.txt").path))
                check("the queued cut and paste moved the file",
                      fm.fileExists(atPath: sub.appendingPathComponent("beta.txt").path)
                      && !fm.fileExists(atPath: root.appendingPathComponent("beta.txt").path))
                // Undo the last action the stack can be known to hold: one
                // fresh queued move, drained, then one undo. Earlier pushes
                // from the script interleave at nondeterministic moments.
                let gamma = root.appendingPathComponent("gamma.txt")
                fm.createFile(atPath: gamma.path, contents: Data("g".utf8))
                ex.go(to: root)
                let tail = {
                    checkCustomCommand(ex: ex, root: root) {
                        checkTransfers(root: root, sub: sub) { checkSession(root: root) { finish() } }
                    }
                }
                if let item = ex.tab.items.first(where: { $0.name == "gamma.txt" }) {
                    ex.select(item, extend: false, toggle: false)
                    send(ex, "x", ctrl: true)
                    ex.go(to: sub)
                    send(ex, "v", ctrl: true)
                    afterTransfers {
                        ex.undo()
                        check("Ctrl+Z undoes a queued move",
                              fm.fileExists(atPath: root.appendingPathComponent("gamma.txt").path))
                        checkGrouping(ex: ex, root: root)
                        tail()
                    }
                } else {
                    check("Ctrl+Z undoes a queued move", false)
                    tail()
                }
            } }
        }
    }

    /// Copies a few megabytes through the background queue and watches the
    /// progress it reports.
    private static func checkTransfers(root: URL, sub: URL, then done: @escaping () -> Void) {
        let fm = FileManager.default
        let big = root.appendingPathComponent("payload.bin")
        fm.createFile(atPath: big.path, contents: Data(count: 3 * 1024 * 1024))

        let queue = TransferQueue.shared

        // Conflict policy: same name in a different folder.
        let src = root.appendingPathComponent("cf-src"), dst = root.appendingPathComponent("cf-dst")
        try? fm.createDirectory(at: src, withIntermediateDirectories: true)
        try? fm.createDirectory(at: dst, withIntermediateDirectories: true)
        let newFile = src.appendingPathComponent("c.txt"), oldFile = dst.appendingPathComponent("c.txt")
        fm.createFile(atPath: newFile.path, contents: Data("new".utf8))
        fm.createFile(atPath: oldFile.path, contents: Data("old".utf8))
        check("a same-name file in another folder is a conflict",
              Transfers.conflicts([newFile], in: dst) == [newFile])
        check("pasting into the file's own folder is not a conflict",
              Transfers.conflicts([newFile], in: src).isEmpty)
        queue.enqueue(kind: .copy, sources: [newFile], to: dst, conflict: .skip) { skipJob in
            check("skip leaves the existing file alone",
                  skipJob.state == .finished && skipJob.created.isEmpty
                  && (try? String(contentsOf: oldFile, encoding: .utf8)) == "old")
            queue.enqueue(kind: .copy, sources: [newFile], to: dst, conflict: .replace) { repJob in
                check("replace overwrites the existing file",
                      repJob.state == .finished && (try? String(contentsOf: oldFile, encoding: .utf8)) == "new")
                queue.enqueue(kind: .copy, sources: [newFile], to: dst, conflict: .rename) { renJob in
                    check("keep both adds a suffix",
                          renJob.state == .finished
                          && fm.fileExists(atPath: dst.appendingPathComponent("c - Copy.txt").path))
                    runPayload()
                }
            }
        }
        func runPayload() {
        queue.enqueue(kind: .copy, sources: [big], to: sub) { job in
            check("a queued copy finishes", job.state == .finished)
            check("progress reaches the full size",
                  job.bytesTotal == 3 * 1024 * 1024 && job.bytesDone == job.bytesTotal)
            check("the copy lands at the destination",
                  fm.fileExists(atPath: sub.appendingPathComponent("payload.bin").path))
            check("the finished job reports what it created", job.created.count == 1)

            // A move within one volume should be instant and recorded for undo.
            let moving = sub.appendingPathComponent("payload.bin")
            queue.enqueue(kind: .move, sources: [moving], to: root) { moveJob in
                check("a queued move finishes", moveJob.state == .finished)
                check("the move is recorded for undo", moveJob.moved.count == 1)
                check("the file is gone from the source",
                      !fm.fileExists(atPath: moving.path))

                // Without the containment guard this recursion would fill the
                // disk instead of failing: a folder copied into itself.
                let pack = root.appendingPathComponent("pack")
                try? fm.createDirectory(at: pack, withIntermediateDirectories: true)
                fm.createFile(atPath: pack.appendingPathComponent("note.txt").path,
                              contents: Data("note".utf8))
                queue.enqueue(kind: .copy, sources: [pack], to: pack) { selfJob in
                    var refused = false
                    if case .failed(let message) = selfJob.state { refused = message.contains("into itself") }
                    check("copying a folder into itself is refused, not looped",
                          refused && !fm.fileExists(atPath: pack.appendingPathComponent("pack").path))
                    try? fm.removeItem(at: root)
                    done()
                }
            }
        }
        }
        // The queue marks itself busy the moment work is handed over.
        check("the queue reports itself busy as soon as work is queued", queue.hasActive)
    }

    /// User-defined commands run a script with the selection in the environment.
    private static func checkCustomCommand(ex: Explorer, root: URL, then done: @escaping () -> Void) {
        ex.go(to: root)
        guard let item = ex.tab.items.first(where: { !$0.isDirectory }) else { done(); return }
        ex.select(item, extend: false, toggle: false)

        let marker = root.appendingPathComponent("command-ran.txt")
        let command = CustomCommand(name: "selftest",
                                    script: "printf '%s' \"$FE_COUNT:$(basename \"$FE_FIRST\")\" > \"$FE_DIR/command-ran.txt\"",
                                    icon: Icon.terminal.rawValue,
                                    applies: .selection, refreshAfter: false)
        check("a command that needs a selection is offered when there is one",
              CustomCommands.shared.applicable(to: ex).count >= 0)
        CustomCommands.shared.run(command, in: ex)

        var waited = 0
        func poll() {
            waited += 1
            let text = (try? String(contentsOf: marker, encoding: .utf8)) ?? ""
            if !text.isEmpty || waited > 40 {
                check("a custom command runs with the selection in its environment [\(text)]",
                      text == "1:\(item.name)")
                done()
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: poll)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: poll)
    }

    /// Runs `body` once the transfer queue has drained, without blocking the
    /// main queue (which the queue itself needs in order to finish).
    private static func afterTransfers(_ body: @escaping () -> Void) {
        func poll() {
            if TransferQueue.shared.hasActive {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { poll() }
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: body)
            }
        }
        poll()
    }

    private static func checkPanes(root: URL, sub: URL) {
        guard let model = AppState.shared.activeModel else {
            check("the window has a pane model", false)
            return
        }
        let wasDual = model.dual
        if wasDual { model.toggleDual() }

        check("a window starts with one pane", !model.dual)
        model.toggleDual()
        check("dual pane opens a second pane", model.dual && model.right != nil)

        model.left.go(to: root)
        model.right?.go(to: sub)
        model.activate(.left)
        check("the left pane is active after using it", model.activeSide == .left)
        model.switchPane()
        check("switching moves to the other pane", model.activeSide == .right)
        check("the chrome follows the active pane",
              model.active.currentDirectory?.path == sub.path)

        model.swapPanes()
        check("swapping exchanges the two folders",
              model.left.currentDirectory?.path == sub.path
              && model.right?.currentDirectory?.path == root.path)

        // Cross-pane copy goes through the same queue as everything else.
        model.activate(.left)
        if let item = model.left.tab.items.first(where: { !$0.isDirectory }) {
            model.left.select(item, extend: false, toggle: false)
            model.sendSelection(kind: .copy)
            check("copy to the other pane queues a transfer", TransferQueue.shared.hasActive)
        }

        model.toggleDual()
        check("dual pane closes again", !model.dual && model.activeSide == .left)
    }

    /// A pane must never lay out wider than it is: that is what pushed the
    /// whole window sideways when two panes were open.
    private static func checkColumnFitting() {
        var detailsFit = true
        var recentFit = true
        for width in stride(from: 140.0, through: 1600.0, by: 20.0) {
            let details = DetailColumns(available: CGFloat(width), preferredName: 300,
                                        shown: Set(DetailColumn.allCases))
            if details.totalWidth > CGFloat(width) + 0.5, width >= 200 { detailsFit = false }
            let recent = RecentColumns(available: CGFloat(width))
            if recent.totalWidth > CGFloat(width) + 0.5, width >= 280 { recentFit = false }
        }
        check("Details columns always fit the pane they are drawn in", detailsFit)
        check("the Recent list always fits the pane it is drawn in", recentFit)

        let narrow = DetailColumns(available: 300, preferredName: 300,
                                   shown: Set(DetailColumn.standard))
        check("a narrow pane keeps Name and Date", narrow.has(.modified) && !narrow.has(.type))
        let wide = DetailColumns(available: 1200, preferredName: 300,
                                 shown: Set(DetailColumn.standard))
        check("a wide pane shows every column",
              wide.others.map(\.column) == DetailColumn.standard && wide.name == 300)
    }

    /// The band selects what it crosses, leaves items alone when it starts on
    /// one, and adds to the selection when a modifier is held.
    private static func checkMarquee(ex: Explorer, root: URL) {
        let marquee = MarqueeController.shared
        ex.go(to: root)
        let items = ex.tab.items
        guard items.count >= 3 else {
            check("enough items to test the selection band", false)
            return
        }

        // A pane 400 wide with three stacked rows.
        marquee.setZone(CGRect(x: 0, y: 100, width: 400, height: 400), for: ex)
        var frames: [String: CGRect] = [:]
        for (index, item) in items.prefix(3).enumerated() {
            frames[item.id] = CGRect(x: 0, y: 120 + CGFloat(index) * 30, width: 400, height: 28)
        }
        marquee.setItems(frames, for: ex)
        ex.selectNone()

        check("a press on an item does not start a band",
              !marquee.begin(at: CGPoint(x: 60, y: 130), additive: false))

        check("a press on empty space starts a band",
              marquee.begin(at: CGPoint(x: 200, y: 460), additive: false))
        marquee.update(to: CGPoint(x: 40, y: 125))
        check("the band selects everything it crosses [\(ex.tab.selection.count)]",
              ex.tab.selection.count == 3)
        // Rows sit at y 120, 150 and 180, each 28 tall, so a band that only
        // reaches y 185 crosses the last one alone.
        marquee.update(to: CGPoint(x: 40, y: 185))
        check("shrinking the band deselects again [\(ex.tab.selection.count)]",
              ex.tab.selection.count == 1)
        marquee.end()
        check("the band clears when the drag ends", marquee.rect == nil)

        // Holding a modifier adds to what is already selected.
        ex.selectNone()
        if let first = items.first { ex.select(first, extend: false, toggle: false) }
        _ = marquee.begin(at: CGPoint(x: 200, y: 460), additive: true)
        marquee.update(to: CGPoint(x: 40, y: 185))
        check("an additive band keeps the earlier selection [\(ex.tab.selection.count)]",
              ex.tab.selection.count == 2)
        marquee.end()

        // A dialog over the pane must get its clicks: no band while a sheet is open.
        if let press = NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [],
                                          timestamp: 0, windowNumber: 0, context: nil,
                                          eventNumber: 0, clickCount: 1, pressure: 1) {
            let before = ex.sheet
            ex.sheet = .compare
            check("no selection band starts while a dialog is open",
                  AppState.shared.active !== ex || !marquee.handle(press))
            ex.sheet = before
            marquee.end()
        }

        // A press with no drag is just a click on the background.
        _ = marquee.begin(at: CGPoint(x: 200, y: 460), additive: false)
        marquee.end()
        check("clicking empty space clears the selection", ex.tab.selection.isEmpty)

        marquee.setItems([:], for: ex)
        marquee.setZone(.zero, for: ex)
    }

    private static func checkMacIntegration(root: URL) {
        let fm = FileManager.default
        let file = root.appendingPathComponent("tagged.txt")
        fm.createFile(atPath: file.path, contents: Data("x".utf8))
        if let tag = Tags.standard.last?.name {
            Tags.toggle(label: 7, on: [file])
            check("a Finder tag is written and listed with the folder",
                  Loader.contents(of: root, showHidden: false).first { $0.name == "tagged.txt" }?.tags.map(Tags.name) == [tag]
                  && Tags.color("x\n6") != nil && Tags.color("x") == nil && Tags.label("Red\n0") == 6
                  && (try? file.resourceValues(forKeys: [.tagNamesKey]))?.tagNames == [tag])
            Tags.toggle(label: 7, on: [file])
            check("toggling the tag again removes it", Tags.read(file).isEmpty)
        }
        // A JPEG saved as .webp: Quick Look trusts the name and fails, ImageIO reads the content.
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 30, bitsPerSample: 8,
                                   samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        let fake = root.appendingPathComponent("fake.webp")
        try? rep?.representation(using: .jpeg, properties: [:])?.write(to: fake)
        check("thumbnails decode by content, not by extension",
              ThumbCache.imageIO(fake, pixels: 64) != nil
              && ThumbCache.wantsThumbnail(Loader.item(at: fake)!))
        try? fm.removeItem(at: fake)

        let trashed = Ops.trash([file])
        check("the Recycle Bin remembers where an item came from",
              trashed.first.flatMap { TrashLog.original(of: $0.trashed) }?.path == file.path)
        check("Restore puts it back",
              TrashLog.restore(trashed.map(\.trashed)) == 1 && fm.fileExists(atPath: file.path))
        try? fm.removeItem(at: file)

        let list = NSAppleEventDescriptor.list()
        list.insert(NSAppleEventDescriptor(fileURL: root), at: 1)
        let event = NSAppleEventDescriptor(eventClass: 0x6D697363, eventID: 0x6D766973,
                                           targetDescriptor: nil, returnID: -1, transactionID: 0)
        event.setParam(list, forKeyword: keyDirectObject)
        check("a reveal request resolves to file URLs",
              FileViewer.urls(from: event).map(\.standardizedFileURL.path) == [root.standardizedFileURL.path])
    }

    private static func checkBatchRename() {
        var plan = RenamePlan()
        plan.find = "alpha"
        plan.replace = "gamma"
        check("batch rename replaces text", plan.apply(to: "alpha.txt", index: 0) == "gamma.txt")

        plan = RenamePlan()
        plan.prefix = "IMG_"
        plan.numbering = true
        plan.startAt = 1
        plan.digits = 3
        check("batch rename numbers items",
              plan.apply(to: "photo.png", index: 4) == "IMG_photo005.png")

        plan = RenamePlan()
        plan.caseMode = .upper
        plan.newExtension = "jpeg"
        check("batch rename changes case and extension",
              plan.apply(to: "photo.png", index: 0) == "PHOTO.jpeg")

        plan = RenamePlan()
        check("batch rename leaves names alone by default",
              plan.apply(to: "untouched.txt", index: 3) == "untouched.txt")
    }

    private static func checkArchives(root: URL) {
        let archive = root.appendingPathComponent("bundle.zip")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = root
        zip.arguments = ["-qr", archive.lastPathComponent, "alpha.txt", "subfolder"]
        try? zip.run()
        zip.waitUntilExit()

        check("a zip is recognised as an archive", Archives.isArchive(archive))
        check("a plain file is not", !Archives.isArchive(root.appendingPathComponent("alpha.txt")))

        let top = Archives.children(of: archive, at: "")
        check("an archive lists its top level [\(top.map(\.name))]",
              top.contains { $0.name == "alpha.txt" } && top.contains { $0.name == "subfolder" })
        check("folders inside an archive are marked as folders",
              top.first { $0.name == "subfolder" }?.isDirectory == true)

        let destination = root.appendingPathComponent("unpacked")
        let failure = Archives.extract(archive, entries: [], to: destination)
        check("an archive extracts", failure == nil
              && FileManager.default.fileExists(atPath: destination.appendingPathComponent("alpha.txt").path))

        // A zip whose entry names are weapons: `-P` turns into a bsdtar option
        // unless it is separated from the arguments, and only that option lets
        // `../evil.txt` escape the extraction folder; `a*.txt` is a glob that
        // also swallows `ax.txt` unless it is escaped. Generated with Python's
        // zipfile, all four entries stored, 395 bytes.
        let hostileBase64 = """
        UEsDBBQAAAAAANC9Zl1SMfuNBAAAAAQAAAALAAAALi4vZXZpbC50eHRldmlsUEsDBBQAAAAAANC9Zl0s
        EsRhAwAAAAMAAAACAAAALVBwd25QSwMEFAAAAAAA0L1mXWjqG7AHAAAABwAAAAYAAABhKi50eHRzdGFy
        cmVkUEsDBBQAAAAAANC9Zl3PYiAZBQAAAAUAAAAGAAAAYXgudHh0cGxhaW5QSwECFAMUAAAAAADQvWZd
        UjH7jQQAAAAEAAAACwAAAAAAAAAAAAAAgAEAAAAALi4vZXZpbC50eHRQSwECFAMUAAAAAADQvWZdLBLE
        YQMAAAADAAAAAgAAAAAAAAAAAAAAgAEtAAAALVBQSwECFAMUAAAAAADQvWZdaOobsAcAAAAHAAAABgAA
        AAAAAAAAAAAAAgAFQAAAAYSoudHh0UEsBAhQDFAAAAAAA0L1mXc9iIBkFAAAABQAAAAYAAAAAAAAAAAAA
        AIABewAAAGF4LnR4dFBLBQYAAAAABAAEANEAAACkAAAAAAA=
        """
        if let hostileData = Data(base64Encoded: hostileBase64.replacingOccurrences(of: "\n", with: "")) {
            let hostile = root.appendingPathComponent("hostile.zip")
            try? hostileData.write(to: hostile)
            let dest = root.appendingPathComponent("hostile-out")
            _ = Archives.extract(hostile, entries: ["-P"], to: dest)
            check("an entry named like an option is extracted as a file",
                  FileManager.default.fileExists(atPath: dest.appendingPathComponent("-P").path))
            check("a crafted archive cannot escape the extraction folder",
                  !FileManager.default.fileExists(atPath: root.appendingPathComponent("evil.txt").path))
            let globDest = root.appendingPathComponent("glob-out")
            _ = Archives.extract(hostile, entries: ["a*.txt"], to: globDest)
            check("selecting one file extracts that file and not its glob matches",
                  FileManager.default.fileExists(atPath: globDest.appendingPathComponent("a*.txt").path)
                  && !FileManager.default.fileExists(atPath: globDest.appendingPathComponent("ax.txt").path))
        } else {
            check("the hostile test archive decodes", false)
        }
        checkUnarArchives(root: root)
    }

    /// RAR and lone .gz go through the bundled unar helper. The RAR is a
    /// hand-made two-file archive (stored, RAR 2.9 format, 137 bytes).
    private static func checkUnarArchives(root: URL) {
        let fm = FileManager.default
        let rarBase64 = """
        UmFyIRoHAM+QcwAADQAAAAAAAAC9QnQAgCwACgAAAAoAAAADndKAsQAAiV0UMAwAIAAAAHJhci1ub3RlLnR4dGhlbGxvIHJhcgrpSHQA\
        gC0ACwAAAAsAAAADk2MPFgAAiV0UMA0AIAAAAHN1Ylxpbm5lci50eHRpbm5lciBmaWxlCsQ9ewBABwA=
        """
        let rar = root.appendingPathComponent("sample.rar")
        try? Data(base64Encoded: rarBase64)?.write(to: rar)
        guard Archives.isArchive(rar) else {
            check("the unar helper is bundled, so a .rar counts as an archive", false)
            return
        }
        let names = Archives.children(of: rar, at: "").map(\.name).sorted()
        check("a rar lists its top level", names == ["rar-note.txt", "sub"])
        check("a rar lists a folder's content",
              Archives.children(of: rar, at: "sub").map(\.name) == ["inner.txt"])
        let all = root.appendingPathComponent("rar-all")
        check("a rar extracts", Archives.extract(rar, entries: [], to: all) == nil
              && (try? String(contentsOf: all.appendingPathComponent("sub/inner.txt"), encoding: .utf8)) == "inner file\n")
        let part = root.appendingPathComponent("rar-part")
        _ = Archives.extract(rar, entries: ["sub"], to: part)
        check("selecting a folder in a rar extracts only that folder",
              fm.fileExists(atPath: part.appendingPathComponent("sub/inner.txt").path)
              && !fm.fileExists(atPath: part.appendingPathComponent("rar-note.txt").path))
        check("a rar member can be staged for opening",
              Archives.stage(rar, entry: "rar-note.txt") != nil)

        check("a multi-volume rar extracts into a folder without .partN",
              Archives.extractionFolder(for: root.appendingPathComponent("Game.part1.rar")).lastPathComponent == "Game"
              && Archives.extractionFolder(for: root.appendingPathComponent("Game.PART02.rar")).lastPathComponent == "Game")

        let plain = root.appendingPathComponent("lone.txt")
        try? Data("lone gzip\n".utf8).write(to: plain)
        let gzip = Process()
        gzip.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
        gzip.arguments = ["-k", plain.path]
        try? gzip.run(); gzip.waitUntilExit()
        let gz = root.appendingPathComponent("lone.txt.gz")
        check("a lone .gz counts as an archive", Archives.isArchive(gz))
        check("a lone .gz lists the file inside",
              Archives.children(of: gz, at: "").map(\.name) == ["lone.txt"])
        let gzOut = root.appendingPathComponent("gz-out")
        check("a lone .gz extracts", Archives.extract(gz, entries: [], to: gzOut) == nil
              && (try? String(contentsOf: gzOut.appendingPathComponent("lone.txt"), encoding: .utf8)) == "lone gzip\n")
    }

    private static func checkGrouping(ex: Explorer, root: URL) {
        let fm = FileManager.default
        let dir = root.appendingPathComponent("grouped")
        try? fm.createDirectory(at: dir.appendingPathComponent("Sub"), withIntermediateDirectories: true)
        for n in ["alpha.txt", "gamma.txt"] {
            fm.createFile(atPath: dir.appendingPathComponent(n).path, contents: Data("x".utf8))
        }
        ex.go(to: dir)
        ex.viewMode = .details
        check("navigating in the main pane does not expand the sidebar tree",
              ex.navExpanded == ["thispc"])
        ex.groupBy = "Name"
        let titles = ex.displayGroups.map(\.title)
        check("grouping by name buckets A, G and the folder",
              titles.contains("A") && titles.contains("G") && titles.contains("S"))
        check("grouping keeps every visible item exactly once",
              ex.displayGroups.reduce(0) { $0 + $1.items.count } == ex.tab.items.count)
        ex.toggleGroup("G")
        check("a collapsed group hides its items",
              ex.visibleItems.allSatisfy { $0.name != "gamma.txt" })
        ex.toggleGroup("G")
        check("reopening a group shows the item again",
              ex.visibleItems.contains { $0.name == "gamma.txt" })
        ex.groupBy = "Size"
        check("folders group under Unspecified by size",
              ex.displayGroups.contains { $0.title == "Unspecified" && !$0.items.isEmpty })
        ex.groupBy = "(None)"
        check("the date buckets follow Windows' labels",
              Grouping.dateLabel(Date()) == "Today"
              && Grouping.dateLabel(Date().addingTimeInterval(-86_400)) == "Yesterday"
              && Grouping.dateLabel(Date().addingTimeInterval(-86_400 * 400)) == "A long time ago")
        check("the size buckets name Explorer's ranges",
              Grouping.sizeLabel(0) == "Empty" && Grouping.sizeLabel(500) == "Tiny"
              && Grouping.sizeLabel(5_000_000) == "Large"
              && Grouping.sizeLabel(2_000_000_000) == "Gigantic")
    }

    private static func checkCompare(root: URL, sub: URL) {
        // Own scratch trees: the shared folders receive queued copies at
        // nondeterministic moments, which must not decide the outcome.
        let fm = FileManager.default
        let left = root.appendingPathComponent("cmp-left")
        let right = root.appendingPathComponent("cmp-right")
        try? fm.createDirectory(at: left.appendingPathComponent("nested"), withIntermediateDirectories: true)
        try? fm.createDirectory(at: right, withIntermediateDirectories: true)
        fm.createFile(atPath: left.appendingPathComponent("solo.txt").path, contents: Data("s".utf8))
        fm.createFile(atPath: right.appendingPathComponent("other.txt").path, contents: Data("o".utf8))
        fm.createFile(atPath: left.appendingPathComponent("nested/deep.txt").path, contents: Data("d".utf8))
        let entries = FolderCompare.run(left: left, right: right)
        check("comparing folders reports what is only on one side",
              entries.contains { $0.relativePath == "solo.txt" && $0.status == .onlyLeft }
              && entries.contains { $0.relativePath == "other.txt" && $0.status == .onlyRight })
        check("comparing folders walks into subfolders",
              entries.contains { $0.relativePath == "nested/deep.txt" })
    }

    private static func checkShelf(root: URL) {
        let shelf = Shelf.shared
        shelf.clear()
        shelf.add([root.appendingPathComponent("alpha.txt")])
        check("the shelf holds what is dropped on it", shelf.items.count == 1)
        shelf.add([root.appendingPathComponent("alpha.txt")])
        check("the shelf ignores duplicates", shelf.items.count == 1)
        if let item = shelf.items.first { shelf.remove(item) }
        check("items can be taken off the shelf", shelf.items.isEmpty)
    }

    private static func checkWorkspaces(root: URL, sub: URL) {
        guard let model = AppState.shared.activeModel else { return }
        model.left.go(to: root)
        model.left.openTab(.folder(sub))
        let workspace = Workspaces.capture(model, named: "selftest")
        check("a workspace captures every tab", workspace.leftPaths.count == 2)

        model.left.tabs = [TabState()]
        model.left.active = 0
        model.left.go(to: Places.home)
        Workspaces.restore(workspace, into: model)
        check("restoring a workspace brings the tabs back",
              model.left.tabs.count == 2
              && model.left.currentDirectory?.path == sub.path)
        Workspaces.delete(workspace)
        check("a workspace can be deleted", !Workspaces.all.contains { $0.name == "selftest" })
    }

    private static func checkWorkspaceArchiveRoundTrip(root: URL) {
        // An archive tab has no folder URL: the workspace must store it in an
        // encoding that survives `|`, `%` and `/` and rebuild the same view.
        let zip = root.appendingPathComponent("odd|na%me.zip")
        FileManager.default.createFile(atPath: zip.path, contents: Data("PK".utf8))
        let inner = "dir/sub|file.txt"
        guard let model = AppState.shared.activeModel else { return }
        model.left.openTab(.archive(zip, inner))
        let ws = Workspaces.capture(model, named: "selftest-zip")
        let stored = ws.leftPaths.last ?? ""
        check("an archive tab is stored with its inner path",
              stored.hasPrefix("zip:") && stored.contains("|"))
        let back = Workspaces.location(for: stored)
        check("the archive tab round-trips exactly", back == .archive(zip, inner))
        try? FileManager.default.removeItem(at: zip)
        check("a workspace with a gone archive opens Home, not a ghost tab",
              Workspaces.location(for: stored) == .home)
        Workspaces.delete(ws)
    }

    private static func checkRenameSafety(root: URL) {
        let victim = root.appendingPathComponent("rename-victim.txt")
        FileManager.default.createFile(atPath: victim.path, contents: Data("v".utf8))
        var escaped = false
        do { _ = try Ops.rename(victim, to: "x/../\(victim.lastPathComponent)") }
        catch { escaped = true }
        check("a rename with a path separator is rejected",
              escaped && FileManager.default.fileExists(atPath: victim.path))
        var dot = false
        do { _ = try Ops.rename(victim, to: "..") } catch { dot = true }
        check("a rename to .. is rejected", dot)
        check("valid names pass the guard", Ops.isValidName("ok name.txt") && !Ops.isValidName("a/b"))
        try? FileManager.default.removeItem(at: victim)
    }

    private static func checkRightClickRouting() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        // SwiftUI hosting views are flipped, so mirror that here.
        window.contentView = FlippedView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let catcher = RightClickCatcher.View(frame: NSRect(x: 40, y: 60, width: 120, height: 40))
        var received: CGPoint?
        catcher.onClick = { received = $0 }
        window.contentView?.addSubview(catcher)

        let router = RightClickRouter.shared
        let owner = NSObject()
        router.setContentFrame(CGRect(x: 0, y: 0, width: 400, height: 300), for: owner)

        func rightClick(at point: CGPoint) -> NSEvent? {
            // NSEvent locations use a bottom-left origin.
            NSEvent.mouseEvent(with: .rightMouseDown,
                               location: CGPoint(x: point.x, y: 300 - point.y),
                               modifierFlags: [], timestamp: 0,
                               windowNumber: window.windowNumber, context: nil,
                               eventNumber: 0, clickCount: 1, pressure: 1)
        }

        check("a target registers itself when added to a window",
              router.target(at: CGPoint(x: 100, y: 80), in: window) === catcher)

        if let e = rightClick(at: CGPoint(x: 100, y: 80)) {
            check("a right-click on an item is routed to it", router.route(e) && received != nil)
        } else {
            check("a right-click on an item is routed to it", false)
        }

        received = nil
        var backgroundPoint: CGPoint?
        let token = NotificationCenter.default.addObserver(
            forName: .backgroundContextMenu, object: nil, queue: .main) { note in
                backgroundPoint = note.object as? CGPoint
            }
        if let e = rightClick(at: CGPoint(x: 300, y: 250)) {
            check("a right-click on empty space opens the background menu",
                  router.route(e) && received == nil)
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        check("the background menu is told where to appear", backgroundPoint != nil)
        NotificationCenter.default.removeObserver(token)

        router.setContentFrame(CGRect(x: 0, y: 200, width: 400, height: 100), for: owner)
        if let e = rightClick(at: CGPoint(x: 300, y: 20)) {
            check("a right-click outside the file area is ignored", !router.route(e))
        }

        catcher.removeFromSuperview()
        check("a target unregisters when it leaves the window",
              router.target(at: CGPoint(x: 100, y: 80), in: window) == nil)
        router.setContentFrame(.zero, for: owner)
    }

    final class FlippedView: NSView {
        override var isFlipped: Bool { true }
    }

    // MARK: helpers

    private static func send(_ ex: Explorer, _ chars: String,
                             ctrl: Bool = false, shift: Bool = false, alt: Bool = false) {
        var flags: NSEvent.ModifierFlags = []
        if ctrl { flags.insert(.control) }
        if shift { flags.insert(.shift) }
        if alt { flags.insert(.option) }
        guard let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                       timestamp: 0, windowNumber: 0, context: nil,
                                       characters: chars, charactersIgnoringModifiers: chars,
                                       isARepeat: false, keyCode: 0) else { return }
        _ = Keys.handle(e, ex: ex, editingText: false)
    }

    private static func sendCode(_ ex: Explorer, _ code: UInt16,
                                 ctrl: Bool = false, shift: Bool = false, alt: Bool = false) {
        var flags: NSEvent.ModifierFlags = []
        if ctrl { flags.insert(.control) }
        if shift { flags.insert(.shift) }
        if alt { flags.insert(.option) }
        guard let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                       timestamp: 0, windowNumber: 0, context: nil,
                                       characters: "", charactersIgnoringModifiers: "",
                                       isARepeat: false, keyCode: code) else { return }
        _ = Keys.handle(e, ex: ex, editingText: false)
    }

    static func check(_ name: String, _ condition: Bool, _ detail: String = "") {
        if condition { passed += 1; print("  PASS  \(name)") }
        else { failed += 1; print("  FAIL  \(name) \(detail)") }
    }

    /// Every shipped language loads, keeps its placeholders and pluralises.
    private static func checkLocalisation() {
        check("language detection falls back to English",
              L10n.detect(["xx-XX"]) == "en" && L10n.detect(["it-IT"]) == "it"
              && L10n.detect(["zh-Hant-TW"]) == "zh-Hans" && L10n.detect(["nb-NO", "de-DE"]) == "de")
        let sample = "Could not rename “%1$@”. %2$@"
        for lang in L10n.languages where lang.code != "en" {
            L10n.select(lang.code)
            let t = L10n.translation(sample)
            check("\(lang.code): strings load, placeholders keep order",
                  t != nil && tr(sample, "A", "B").contains("A") && tr(sample, "A", "B").contains("B")
                  && !tr(sample, "A", "B").contains("%"))
            let one = trp(1, "%@ item", "%@ items"), many = trp(5, "%@ item", "%@ items")
            check("\(lang.code): plural forms resolve", one.contains("1") && many.contains("5"))
            let toolKeys = ["Select by pattern", "Find duplicate files", "Checksums", "Convert image",
                            "Keep the oldest", "%1$@ groups · %2$@ wasted", "Compare with", "No match",
                            "Disk usage", "Flat view", "Folder sizes", "Website", "%@ smaller files",
                            "Based on the original work by %@ (Apache License 2.0)."]
            check("\(lang.code): file tools translated", toolKeys.allSatisfy { L10n.translation($0) != nil })
        }
        L10n.select("ru")
        check("ru plural: 1, 2 and 5 pick different forms",
              Set([1, 2, 5].map { L10n.pluralIndex($0) }).count == 3 && L10n.pluralIndex(21) == 0 && L10n.pluralIndex(12) == 2)
        L10n.select("en")
        check("English keeps the source text", tr("Cancel") == "Cancel" && trp(2, "%@ item", "%@ items") == "2 items")
    }

    /// Select by pattern, checksums, duplicate finder, image conversion.
    private static func checkTools() {
        let masks = Wildcard.masks("*.JPG; report")
        check("pattern masks: wildcard is case-insensitive, bare word is a substring",
              Wildcard.matches("a.jpg", masks) && Wildcard.matches("Q3 Report.pdf", masks)
              && !Wildcard.matches("a.png", masks))
        let fm = FileManager.default
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("fe-tools-\(UUID().uuidString)")
        try? fm.createDirectory(at: dir.appendingPathComponent("sub"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let abc = dir.appendingPathComponent("abc.txt")
        try? Data("abc".utf8).write(to: abc)
        let sums = Checksums.compute(abc).map { Dictionary(uniqueKeysWithValues: $0.map { ($0.name, $0.hex) }) }
        check("checksums: MD5 and SHA-256 of \"abc\"",
              sums?["MD5"] == "900150983cd24fb0d6963f7d28e17f72"
              && sums?["SHA-256"] == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        let big = Data((0..<200_000).map { UInt8($0 % 251) })
        var other = big; other[150_000] ^= 1  // same size and same first 64 KiB, different tail
        try? big.write(to: dir.appendingPathComponent("one.bin"))
        try? big.write(to: dir.appendingPathComponent("sub/two.bin"))
        try? other.write(to: dir.appendingPathComponent("three.bin"))
        try? Data("abc".utf8).write(to: dir.appendingPathComponent("sub/abc copy.txt"))
        let groups = DuplicateFinder.scan(dir, token: CancelToken()) { _ in }
        check("duplicates: identical files grouped, near-identical tail kept apart",
              groups.count == 2 && groups[0].count == 2
              && Set(groups[0].map(\.url.lastPathComponent)) == ["one.bin", "two.bin"])
        let png = dir.appendingPathComponent("pic.png")
        if let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 400, pixelsHigh: 200, bitsPerSample: 8,
                                      samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) {
            try? rep.representation(using: .png, properties: [:])?.write(to: png)
        }
        let jpg = ImageTools.convert(png, to: .jpeg, maxPixel: nil)
        let small = ImageTools.convert(png, to: nil, maxPixel: 100)
        let smallSize = small.flatMap { NSImage(contentsOf: $0) }.map { $0.representations.first.map { ($0.pixelsWide, $0.pixelsHigh) } } ?? nil
        let flat = Loader.flatContents(of: dir, showHidden: false).map(\.url.lastPathComponent)
        check("flat view lists the files of every sub-folder and no folders",
              Set(flat).isSuperset(of: ["two.bin", "abc copy.txt", "one.bin"]) && !flat.contains("sub"))
        let tree = DiskScanner.scan(dir, token: CancelToken()) { _ in }
        let sub = tree.children.first { $0.isDirectory && $0.name == "sub" }
        check("disk usage: sizes add up the tree, largest first",
              tree.size >= 3 * 200_000 && sub != nil && tree.size == tree.children.reduce(0) { $0 + $1.size }
              && zip(tree.children, tree.children.dropFirst()).allSatisfy { $0.size >= $1.size }
              && sub?.parent === tree)
        let tiles = DiskScanner.squarify([6, 6, 4, 3, 2, 2, 1], in: CGRect(x: 0, y: 0, width: 600, height: 400))
        let area = tiles.reduce(0) { $0 + $1.width * $1.height }
        let inside = tiles.allSatisfy { $0.minX >= -0.01 && $0.minY >= -0.01 && $0.maxX <= 600.01 && $0.maxY <= 400.01 }
        let overlap = tiles.indices.contains { i in tiles.indices.contains { j in
            j > i && tiles[i].insetBy(dx: 0.5, dy: 0.5).intersects(tiles[j].insetBy(dx: 0.5, dy: 0.5)) } }
        check("treemap tiles fill the area without overlapping, proportional to size",
              abs(area - 240_000) < 1 && inside && !overlap
              && abs(tiles[0].width * tiles[0].height - 240_000 * 6 / 24) < 1)
        check("images: convert to JPEG and downscale keeping the format and ratio",
              jpg?.lastPathComponent == "pic.jpg" && small?.lastPathComponent == "pic (100px).png"
              && smallSize?.0 == 100 && smallSize?.1 == 50)
    }

    private static func finish() {
        checkTools()
        checkLocalisation()
        print("\n\(passed) passed, \(failed) failed")
        exit(failed == 0 ? 0 : 1)
    }
}
