import SwiftUI
import AppKit

// MARK: - Window registry

final class AppState {
    static let shared = AppState()
    private var map: [ObjectIdentifier: WindowModel] = [:]
    private var windows: [NSWindow] = []

    func register(window: NSWindow, model: WindowModel) {
        map[ObjectIdentifier(window)] = model
        if !windows.contains(window) { windows.append(window) }
        // Closed windows must leave the registry, or every close/reopen cycle
        // leaks the window, its hosting view, both Explorers and their folder
        // watchers — and new windows would cascade from a dead window's frame.
        var observation: NSObjectProtocol?
        observation = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { [weak self] note in
            guard let self, let w = note.object as? NSWindow else { return }
            if let observation { NotificationCenter.default.removeObserver(observation) }
            self.map.removeValue(forKey: ObjectIdentifier(w))
            self.windows.removeAll { $0 === w }
        }
    }

    /// The window a pane belongs to. Zone frames are each window's own root
    /// coordinates, so window-scoped hit tests need this to avoid picking a
    /// same-sized pane out of another window.
    func window(for explorer: Explorer) -> NSWindow? {
        windows.first { window in
            guard let m = model(for: window) else { return false }
            return m.left === explorer || m.right === explorer
        }
    }

    var hasWindows: Bool { !windows.isEmpty }

    func model(for window: NSWindow?) -> WindowModel? {
        guard let window else { return nil }
        return map[ObjectIdentifier(window)]
    }

    func explorer(for window: NSWindow?) -> Explorer? { model(for: window)?.active }

    var activeModel: WindowModel? {
        model(for: NSApp.keyWindow) ?? model(for: NSApp.mainWindow) ?? map.values.first
    }

    var active: Explorer? { activeModel?.active }

    @discardableResult
    func openNewWindow(at location: Location = .home) -> NSWindow {
        // WINEXP_SIZE=1400x900 opens at a given size, for screenshots.
        var size = NSSize(width: 1135, height: 640)
        if let spec = ProcessInfo.processInfo.environment["WINEXP_SIZE"] {
            let parts = spec.split(separator: "x").compactMap { Double($0) }
            if parts.count == 2 { size = NSSize(width: parts[0], height: parts[1]) }
        }
        let window = ExplorerWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.title = "File Explorer"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.standardWindowButton(.closeButton)?.isHidden = true
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.isMovableByWindowBackground = false
        window.minSize = NSSize(width: 780, height: 480)
        window.backgroundColor = NSColor(Win.chrome)

        let hosting = NSHostingView(rootView: ContentView(start: location))
        // Draw right up into the title bar area and never let content resize
        // the window (which used to push the details pane off screen).
        hosting.safeAreaRegions = []
        hosting.sizingOptions = []
        window.contentView = hosting
        window.isReleasedWhenClosed = false
        if let last = windows.last {
            window.setFrameOrigin(NSPoint(x: last.frame.origin.x + 28, y: last.frame.origin.y - 28))
        } else {
            window.center()
        }
        clampToScreen(window)
        window.makeKeyAndOrderFront(nil)
        windows.append(window)
        return window
    }
}

/// Keeps a window fully on the active screen.
func clampToScreen(_ window: NSWindow) {
    guard let visible = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
    var f = window.frame
    f.size.width = min(f.width, visible.width)
    f.size.height = min(f.height, visible.height)
    f.origin.x = min(max(f.origin.x, visible.minX), visible.maxX - f.width)
    f.origin.y = min(max(f.origin.y, visible.minY), visible.maxY - f.height)
    if f != window.frame { window.setFrame(f, display: true) }
}

/// Lets the borderless-looking window still take key/main status.
final class ExplorerWindow: NSWindow, NSServicesMenuRequestor {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    // Publishing the selection as file URLs is all the Services menu needs to
    // offer every Finder service and Quick Action for the selected files.
    override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?,
                                 returnType: NSPasteboard.PasteboardType?) -> Any? {
        if returnType == nil, let sendType, [.fileURL, .string].contains(sendType),
           !(firstResponder is NSTextView),
           let ex = AppState.shared.explorer(for: self), !ex.selectedItems.isEmpty {
            return self
        }
        return super.validRequestor(forSendType: sendType, returnType: returnType)
    }

    func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        guard let urls = AppState.shared.explorer(for: self)?.selectedItems.map(\.url),
              !urls.isEmpty else { return false }
        pboard.clearContents()
        return pboard.writeObjects(urls as [NSURL])
    }
}

// MARK: - Delegate

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var keyMonitor: Any?
    private var scrollMonitor: Any?
    private var rightClickMonitor: Any?
    private var marqueeMonitor: Any?
    private var blurMonitor: Any?
    /// Set when the launch came from "open this folder" / a reveal request:
    /// that event already opened a window, so the default Home one is skipped.
    var openedFromEvent = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()
        NotificationCenter.default.addObserver(forName: .languageChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.buildMenu() }
        }
        Settings.shared.applyTheme()
        let env = ProcessInfo.processInfo.environment
        if env["WINEXP_TEST"] == "drop" { DropHighlight.forceOn = true }
        let start: Location = env["WINEXP_START"].map { .folder(URL(fileURLWithPath: $0)) } ?? .home
        FileViewer.installRevealHandler(self)
        if !(openedFromEvent && AppState.shared.hasWindows) {
            AppState.shared.openNewWindow(at: start)
        }
        installKeyHandler()
        NSApp.activate(ignoringOtherApps: true)
        if env["WINEXP_SELFTEST"] == nil && env["WINEXP_DEMO"] == nil && env["WINEXP_SNAPSHOT"] == nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { Updater.checkAtLaunch(); Updater.startPeriodicChecks() }
        }
        if env["WINEXP_SELFTEST"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { SelfTest.run() }
        }
        if let dir = env["WINEXP_DEMO"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { Demo.run(into: dir) }
        }
        if let path = env["WINEXP_SNAPSHOT"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { self.snapshot(to: path) }
        }
    }

    /// Development helper: renders the window to a PNG so the layout can be checked.
    private func snapshot(to path: String) {
        guard let window = NSApp.windows.first(where: { $0.isVisible }),
              let view = window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: path))
        }
        if ProcessInfo.processInfo.environment["WINEXP_SNAPSHOT_EXIT"] != nil {
            NSApp.terminate(nil)
        }
    }

    @objc private func checkForUpdates() { Updater.check(manual: true) }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard TransferQueue.shared.hasActive else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = tr("Files are still being copied or moved.")
        alert.informativeText = tr("Quitting now stops the transfers that have not finished.")
        alert.addButton(withTitle: tr("Keep working"))
        alert.addButton(withTitle: tr("Quit anyway"))
        return alert.runModal() == .alertFirstButtonReturn ? .terminateCancel : .terminateNow
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { AppState.shared.openNewWindow() }
        return true
    }

    // MARK: Menu bar (kept minimal; the app's own UI carries the commands)

    private func buildMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: tr("About File Explorer"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        let upd = appMenu.addItem(withTitle: tr("Check for Updates…"), action: #selector(checkForUpdates), keyEquivalent: "")
        upd.target = self
        appMenu.addItem(.separator())
        let services = appMenu.addItem(withTitle: tr("Services"), action: nil, keyEquivalent: "")
        let servicesMenu = NSMenu(title: tr("Services"))
        services.submenu = servicesMenu
        NSApp.servicesMenu = servicesMenu
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: tr("Hide File Explorer"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: tr("Quit File Explorer"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: tr("Edit"))
        editMenu.addItem(withTitle: tr("Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: tr("Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: tr("Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: tr("Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: tr("Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: tr("Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: tr("Window"))
        windowMenu.addItem(withTitle: tr("Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: tr("Zoom"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)
        NSApp.windowsMenu = windowMenu

        NSApp.mainMenu = main
    }

    // MARK: Keyboard

    private var editingText: Bool {
        guard let r = NSApp.keyWindow?.firstResponder else { return false }
        return r is NSTextView || r is NSTextField
    }

    private func installKeyHandler() {
        // Item taps read the modifiers from the press, not from the moment the
        // tap resolves, so a quick Shift-click still extends the selection.
        ClickModifiers.shared.install()
        // SwiftUI views never claim first responder, so a click on the listing
        // leaves the address bar, the search box or a rename field holding
        // the keyboard: Space, Cmd+Backspace and every other shortcut would
        // go on typing into it. A click outside the field ends the edit.
        blurMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { event in
            TextFocus.endOnClickOutside(event)
            return event
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let ex = AppState.shared.active else { return event }
            let handled = Keys.handle(event, ex: ex, editingText: self.editingText)
            if handled, QuickLook.shared.isVisible { QuickLook.shared.refresh(ex) }
            return handled ? nil : event
        }
        marqueeMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { event in
            MarqueeController.shared.handle(event) ? nil : event
        }
        rightClickMonitor = NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown) { event in
            RightClickRouter.shared.route(event) ? nil : event
        }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            // Ctrl+wheel cycles icon sizes, as in Explorer.
            guard event.modifierFlags.contains(.control) || event.modifierFlags.contains(.command) else {
                return event
            }
            let modes: [ViewMode] = [.details, .smallIcons, .mediumIcons, .largeIcons, .extraLargeIcons]
            let prefs = Prefs.shared
            // A trackpad fires dozens of tiny events per swipe: accumulate them
            // so one gesture steps one size at a time. A wheel notch steps at once.
            if event.phase == .began || event.phase == .mayBegin { WheelZoom.accumulated = 0 }
            WheelZoom.accumulated += event.scrollingDeltaY
            let threshold: CGFloat = event.hasPreciseScrollingDeltas ? 14 : 0.5
            guard abs(WheelZoom.accumulated) >= threshold else { return nil }
            let up = WheelZoom.accumulated > 0
            WheelZoom.accumulated = 0
            let i = modes.firstIndex(of: prefs.viewMode) ?? 0
            prefs.viewMode = modes[up ? min(modes.count - 1, i + 1) : max(0, i - 1)]
            return nil
        }
    }
}

enum TextFocus {
    static func endOnClickOutside(_ event: NSEvent) {
        guard let w = NSApp.keyWindow, let editor = w.firstResponder as? NSTextView,
              editor.isFieldEditor, let field = editor.delegate as? NSView else { return }
        if event.window === w, let hit = w.contentView?.hitTest(event.locationInWindow),
           hit === field || hit.isDescendant(of: field) { return }
        // After the click is delivered: resigning a SwiftUI field mid-click
        // re-renders the view under the pointer and the click is lost. A
        // click that moved focus into another field leaves that one alone.
        DispatchQueue.main.async {
            guard w.firstResponder === editor, editor.delegate === field as AnyObject else { return }
            w.makeFirstResponder(nil)
        }
    }
}

enum WheelZoom { static var accumulated: CGFloat = 0 }

/// Windows' Win+D: hide every app so the desktop itself is showing, and put
/// them back when it is pressed again.
enum DesktopReveal {
    private static var hiddenApps: [NSRunningApplication] = []

    static func toggle() {
        if !hiddenApps.isEmpty {
            hiddenApps.forEach { $0.unhide() }
            hiddenApps = []
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let others = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular
                && !$0.isHidden
                && $0.processIdentifier != NSRunningApplication.current.processIdentifier
        }
        hiddenApps = others
        others.forEach { $0.hide() }
        NSApp.hide(nil)
    }
}

// MARK: - Windows File Explorer key bindings
//
// Every binding is looked up in Settings, so it can be re-mapped. Both Ctrl
// (as on Windows) and Command (as Mac users expect) act as the "Ctrl"
// modifier; Option stands in for Alt.

/// Lets the settings dialog grab the next keystroke when recording a shortcut.
final class KeyCapture {
    static let shared = KeyCapture()
    var pending: ((KeyChord) -> Void)?
    var isCapturing: Bool { pending != nil }

    func consume(_ event: NSEvent) -> Bool {
        guard let handler = pending else { return false }
        if event.keyCode == 53 { pending = nil; return true }          // Esc cancels
        let chord = KeyChord.from(event)
        // A bare modifier press isn't a usable shortcut.
        guard chord.char != nil || chord.code != nil else { return true }
        pending = nil
        handler(chord)
        return true
    }
}

enum Keys {
    static func handle(_ event: NSEvent, ex: Explorer, editingText: Bool) -> Bool {
        if KeyCapture.shared.consume(event) { return true }

        let code = event.keyCode
        let shift = event.modifierFlags.contains(.shift)
        let ctrl = event.modifierFlags.contains(.command) || event.modifierFlags.contains(.control)
        let alt = event.modifierFlags.contains(.option)

        // A dialog owns the keyboard: Enter presses its main button, Escape
        // closes it, and nothing reaches the files behind it.
        if ex.sheet != nil {
            if code == 53 { return DialogKey.press(.cancel, in: NSApp.keyWindow) }
            if editingText || ctrl { return false }
            if code == 36 || code == 76 { _ = DialogKey.press(.primary, in: NSApp.keyWindow) }
            return code != 48   // Tab still moves between the fields
        }

        // While a field is being edited, only Escape is ours.
        if editingText {
            if code == 53 {
                NotificationCenter.default.post(name: .explorerCommand, object: ExplorerCommand.closeMenus)
            }
            return false
        }

        if let command = Settings.shared.command(for: event) {
            perform(command, ex: ex)
            return true
        }

        // Ctrl+1..9 jump between tabs (a convenience beyond Explorer's own set).
        if ctrl && !shift && !alt, let n = digit(code), n >= 1 {
            ex.selectTab(n == 9 ? ex.tabs.count - 1 : n - 1)
            return true
        }

        // Built-ins that aren't re-mappable.
        switch code {
        case 36, 76:                                                    // Enter
            ex.openSelection(); return true
        case 53:                                                        // Escape
            if QuickLook.shared.isVisible { QuickLook.shared.close(); return true }
            NotificationCenter.default.post(name: .explorerCommand, object: ExplorerCommand.closeMenus)
            if ex.tab.editing != nil { ex.tab.editing = nil }
            else if !ex.tab.search.isEmpty { ex.updateSearch("") }
            else { ex.selectNone() }
            return true
        case 123, 124, 125, 126: arrow(code, ex: ex, extend: shift); return true
        case 115: ex.selectFirst(); return true
        case 119: ex.selectLast(); return true
        case 116, 121:                                                  // Page Up / Page Down
            let marquee = MarqueeController.shared
            let page = Prefs.shared.viewMode == .list ? marquee.perLine(for: ex, vertical: true)
                : marquee.rowsPerPage(for: ex) * marquee.perLine(for: ex)
            ex.moveSelection(by: code == 116 ? -page : page, extend: shift)
            return true
        case 49 where !ctrl && !shift && !alt:                          // Space: Quick Look
            QuickLook.shared.toggle(ex); return true
        case 49:                                                        // Ctrl+Space: toggle selection
            if let lead = ex.tab.lead, let item = ex.tab.items.first(where: { $0.id == lead }) {
                ex.select(item, extend: false, toggle: true)
                return true
            }
            return false
        default: break
        }

        // Type-ahead selection.
        if !ctrl && !alt, let s = event.characters, s.count == 1,
           let scalar = s.unicodeScalars.first,
           CharacterSet.alphanumerics.contains(scalar) || scalar == "." || scalar == "_" || scalar == "-" {
            ex.typeSelect(s)
            return true
        }

        return false
    }

    static func perform(_ command: Command, ex: Explorer) {
        let prefs = Prefs.shared
        switch command {
        case .copy: ex.copySelection()
        case .cut: ex.cutSelection()
        case .paste: ex.paste()
        case .pasteShortcut: ex.pasteShortcut()
        case .copyPath: ex.copyPath()
        case .undo: ex.undo()
        case .redo: ex.redo()
        case .selectAll: ex.selectAll()
        case .selectNone: ex.selectNone()
        case .invertSelection: ex.invertSelection()
        case .rename: ex.beginRename()
        case .delete: ex.deleteSelection(permanent: false)
        case .deletePermanent: ex.deleteSelection(permanent: true)
        case .newFolder: ex.newFolder()
        case .newTextDocument: ex.newFile(named: "New Text Document.txt")
        case .compress: ex.zipSelection()
        case .createShortcut:
            if let dir = ex.currentDirectory {
                Ops.makeShortcut(for: ex.selectedItems.map(\.url), in: dir); ex.reload()
            }
        case .newTab: ex.openTab()
        case .closeTab: ex.closeTab(ex.active)
        case .reopenTab: ex.reopenClosedTab()
        case .nextTab: ex.nextTab()
        case .prevTab: ex.prevTab()
        case .newWindow: AppState.shared.openNewWindow(at: ex.tab.location)
        case .goHome: ex.go(to: .home)
        case .goDesktop: ex.go(to: Places.desktop)
        case .showDesktop: DesktopReveal.toggle()
        case .toggleDualPane: AppState.shared.activeModel?.toggleDual()
        case .switchPane: AppState.shared.activeModel?.switchPane()
        case .swapPanes: AppState.shared.activeModel?.swapPanes()
        case .copyToOtherPane: AppState.shared.activeModel?.sendSelection(kind: .copy)
        case .moveToOtherPane: AppState.shared.activeModel?.sendSelection(kind: .move)
        case .batchRename:
            let selection = ex.selectedItems
            if selection.isEmpty { NSSound.beep() } else { ex.sheet = .batchRename(selection) }
        case .compareFolders: ex.sheet = .compare
        case .selectPattern: ex.sheet = .selectPattern
        case .findDuplicates: ex.sheet = .duplicates
        case .flatView: ex.toggleFlat()
        case .folderSizes: prefs.folderSizes.toggle(); ex.resort()
        case .diskUsage: ex.sheet = .diskUsage(nil)
        case .connectServer: ex.sheet = .connectServer
        case .workspaces: ex.sheet = .workspaces
        case .toggleShelf: prefs.showShelf.toggle()
        case .extractArchive: ex.extractSelection()
        case .goDownloads: ex.go(to: Places.downloads)
        case .goDocuments: ex.go(to: Places.documents)
        case .goPictures: ex.go(to: Places.pictures)
        case .goMusic: ex.go(to: Places.music)
        case .goVideos: ex.go(to: Places.videos)
        case .goThisPC: ex.go(to: .thisPC)
        case .refresh: ex.reload()
        case .back: ex.back()
        case .forward: ex.forward()
        case .up: ex.up()
        case .focusAddress:
            NotificationCenter.default.post(name: .explorerCommand, object: ExplorerCommand.focusAddress)
        case .focusSearch:
            NotificationCenter.default.post(name: .focusSearch, object: nil)
        case .properties: ex.showProperties()
        case .openTerminal:
            if let dir = ex.currentDirectory {
                NSWorkspace.shared.open([dir],
                    withApplicationAt: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"),
                    configuration: NSWorkspace.OpenConfiguration())
            }
        case .showInFinder:
            FileViewer.showInFinder(ex.selectedItems.map(\.url))
        case .toggleHidden: prefs.showHidden.toggle(); ex.reload()
        case .toggleExtensions: prefs.showExtensions.toggle()
        case .toggleNavPane: prefs.showNavPane.toggle()
        case .toggleDetailsPane: prefs.showDetailsPane.toggle()
        case .togglePreviewPane: prefs.showPreviewPane.toggle()
        case .fullScreen: NSApp.keyWindow?.toggleFullScreen(nil)
        case .openSettings:
            NotificationCenter.default.post(name: .explorerCommand, object: ExplorerCommand.openSettings)
        case .viewExtraLarge: prefs.viewMode = .extraLargeIcons
        case .viewLarge: prefs.viewMode = .largeIcons
        case .viewMedium: prefs.viewMode = .mediumIcons
        case .viewSmall: prefs.viewMode = .smallIcons
        case .viewList: prefs.viewMode = .list
        case .viewDetails: prefs.viewMode = .details
        case .viewTiles: prefs.viewMode = .tiles
        case .viewContent: prefs.viewMode = .content
        }
    }

    private static func digit(_ code: UInt16) -> Int? {
        KeyChord.digitCodes.first { $0.value == code }?.key
    }

    /// Arrows follow the layout: along the row and across rows in the icon
    /// views, along the column and across columns in List. In the row views
    /// left and right walk the folder tree instead.
    private static func arrow(_ code: UInt16, ex: Explorer, extend: Bool) {
        let forward = code == 124 || code == 125, sideways = code == 123 || code == 124
        let marquee = MarqueeController.shared
        let step: Int
        switch Prefs.shared.viewMode {
        case .extraLargeIcons, .largeIcons, .mediumIcons, .smallIcons, .tiles:
            step = sideways ? 1 : marquee.perLine(for: ex)
        case .list:
            step = sideways ? marquee.perLine(for: ex, vertical: true) : 1
        default:
            if sideways {
                if code == 123 { ex.up() }
                else if let f = ex.selectedItems.first, f.isDirectory, !f.isPackage { ex.open(f) }
                return
            }
            step = 1
        }
        ex.moveSelection(by: forward ? step : -step, extend: extend)
    }
}
