import AppKit

/// The menu bar, built from the same `Command` list as the shortcuts, so both
/// always offer the same things under the same names and keys.
final class MenuBar: NSObject, NSMenuItemValidation, NSMenuDelegate {
    static let shared = MenuBar()

    /// nil is a separator.
    static let file: [Command?] = [.newWindow, .newTab, nil, .newFolder, .newTextDocument, .createShortcut, nil,
                                   .rename, .batchRename, .compress, .addToArchive, .extractArchive, nil, .delete, .deletePermanent, nil,
                                   .properties, .showInFinder, .openTerminal, nil, .closeTab, .reopenTab]
    /// Follows the standard items, which text fields share with the file list.
    static let edit: [Command?] = [.pasteShortcut, .copyPath, nil, .selectNone, .invertSelection, .selectPattern, nil, .focusSearch]
    static let view: [Command?] = [.viewExtraLarge, .viewLarge, .viewMedium, .viewSmall, .viewList, .viewDetails,
                                   .viewTiles, .viewContent, .viewColumns, nil,
                                   .toggleNavPane, .toggleDetailsPane, .togglePreviewPane, .toggleShelf, nil,
                                   .toggleHidden, .toggleExtensions, .folderSizes, .flatView, nil,
                                   .refresh, .fullScreen]
    static let go: [Command?] = [.back, .forward, .up, nil, .goHome, .goDesktop, .goDownloads, .goDocuments, .goPictures,
                                 .goMusic, .goVideos, .goThisPC, nil, .focusAddress, .connectServer]
    static let tools: [Command?] = [.commandPalette, nil, .compareFolders, .findDuplicates, .diskUsage, .workspaces, nil,
                                    .toggleDualPane, .switchPane, .swapPanes, .copyToOtherPane, .moveToOtherPane, nil, .showDesktop]
    static let window: [Command?] = [.nextTab, .prevTab]
    /// In the menu bar under the standard names macOS gives them.
    static let standard: Set<Command> = [.undo, .redo, .cut, .copy, .paste, .selectAll, .openSettings]

    func install(checkForUpdates: @escaping () -> Void) {
        updates = checkForUpdates
        let main = NSMenu()

        let app = submenu("", in: main)
        app.addItem(withTitle: tr("About File Explorer"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(withTitle: tr("Check for Updates…"), action: #selector(runUpdateCheck), keyEquivalent: "").target = self
        app.addItem(.separator())
        add([.openSettings], to: app)
        app.addItem(.separator())
        let services = NSMenu(title: tr("Services"))
        app.addItem(withTitle: tr("Services"), action: nil, keyEquivalent: "").submenu = services
        NSApp.servicesMenu = services
        app.addItem(.separator())
        app.addItem(withTitle: tr("Hide File Explorer"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: tr("Quit File Explorer"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        generated(tr("File"), Self.file, in: main)

        // Real key equivalents here: text fields rely on them.
        let edit = submenu(tr("Edit"), in: main)
        edit.addItem(withTitle: tr("Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: tr("Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: tr("Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: tr("Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: tr("Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: tr("Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        add(Self.edit, to: edit, keys: false)

        generated(tr("View"), Self.view, in: main)
        generated(tr("Go"), Self.go, in: main)
        generated(tr("Tools"), Self.tools, in: main)

        let window = submenu(tr("Window"), in: main)
        window.addItem(withTitle: tr("Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: tr("Zoom"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        window.addItem(.separator())
        add(Self.window, to: window, keys: false)
        NSApp.windowsMenu = window

        let help = submenu(tr("Help"), in: main)
        help.addItem(withTitle: tr("File Explorer Help"), action: #selector(openHelp), keyEquivalent: "").target = self
        NSApp.helpMenu = help

        NSApp.mainMenu = main
    }

    private var updates: () -> Void = {}
    @objc private func runUpdateCheck() { updates() }
    @objc private func openHelp() {
        NSWorkspace.shared.open(URL(string: "https://github.com/Swallow74/file-explorer-mac#readme")!)
    }

    private func submenu(_ title: String, in main: NSMenu) -> NSMenu {
        let item = NSMenuItem(), menu = NSMenu(title: title)
        item.submenu = menu
        main.addItem(item)
        return menu
    }

    private func generated(_ title: String, _ commands: [Command?], in main: NSMenu) {
        let menu = submenu(title, in: main)
        menu.delegate = self
        add(commands, to: menu)
    }

    /// `keys` shows the shortcut; only for menus whose delegate keeps AppKit
    /// from acting on it.
    private func add(_ commands: [Command?], to menu: NSMenu, keys: Bool = true) {
        for command in commands {
            guard let command else { menu.addItem(.separator()); continue }
            let item = menu.addItem(withTitle: command.title, action: #selector(run(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = command.rawValue
            if keys, let chord = Settings.shared.chords(for: command).first, let key = chord.menuKey {
                item.keyEquivalent = key
                item.keyEquivalentModifierMask = chord.menuModifiers
            }
        }
    }

    /// `Keys` already handles every shortcut, and knows when a text field has
    /// the keyboard; the menu only displays them.
    func menuHasKeyEquivalent(_ menu: NSMenu, for event: NSEvent, target: AutoreleasingUnsafeMutablePointer<AnyObject?>,
                              action: UnsafeMutablePointer<Selector?>) -> Bool { false }

    @objc private func run(_ sender: NSMenuItem) {
        guard let command = command(of: sender) else { return }
        guard let ex = AppState.shared.active else { AppState.shared.openNewWindow(); return }
        Keys.perform(command, ex: ex)
    }

    private func command(of item: NSMenuItem) -> Command? {
        (item.representedObject as? String).flatMap(Command.init(rawValue:))
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let command = command(of: item) else { return true }
        guard let ex = AppState.shared.active, ex.sheet == nil else { return false }
        item.state = command.isOn(ex) ? .on : .off
        return command.isAvailable(ex)
    }
}

extension KeyChord {
    var menuKey: String? {
        if let char { return char }
        guard let code else { return nil }
        let special: [UInt16: Int] = [
            36: 13, 48: 9, 49: 32, 51: 8, 53: 27, 115: NSHomeFunctionKey, 116: NSPageUpFunctionKey, 117: NSDeleteFunctionKey,
            119: NSEndFunctionKey, 121: NSPageDownFunctionKey, 123: NSLeftArrowFunctionKey, 124: NSRightArrowFunctionKey,
            125: NSDownArrowFunctionKey, 126: NSUpArrowFunctionKey, 122: NSF1FunctionKey, 120: NSF2FunctionKey, 99: NSF3FunctionKey,
            118: NSF4FunctionKey, 96: NSF5FunctionKey, 97: NSF6FunctionKey, 98: NSF7FunctionKey, 100: NSF8FunctionKey,
            101: NSF9FunctionKey, 109: NSF10FunctionKey, 103: NSF11FunctionKey, 111: NSF12FunctionKey]
        if let s = special[code] { return UnicodeScalar(s).map { String(Character($0)) } }
        return KeyChord.names[code].flatMap { $0.count == 1 ? $0 : nil }
    }

    var menuModifiers: NSEvent.ModifierFlags {
        var m: NSEvent.ModifierFlags = []
        if ctrl { m.insert(.command) }
        if shift { m.insert(.shift) }
        if alt { m.insert(.option) }
        return m
    }
}

extension Command {
    /// The tick beside a menu item.
    func isOn(_ ex: Explorer) -> Bool {
        let p = Prefs.shared
        switch self {
        case .toggleNavPane: return p.showNavPane
        case .toggleDetailsPane: return p.showDetailsPane
        case .togglePreviewPane: return p.showPreviewPane
        case .toggleShelf: return p.showShelf
        case .toggleHidden: return p.showHidden
        case .toggleExtensions: return p.showExtensions
        case .folderSizes: return p.folderSizes
        case .flatView: return ex.isFlat
        case .toggleDualPane: return AppState.shared.activeModel?.dual ?? false
        default: return ex.viewMode.viewCommand == self
        }
    }

    /// Whether the command would do anything right now.
    func isAvailable(_ ex: Explorer) -> Bool {
        let selected = !ex.tab.selection.isEmpty
        if ex.remote != nil {
            switch self {
            case .copy, .rename, .delete, .deletePermanent: return selected
            case .newFolder: return true
            case .paste: return Clipboard.hasFiles
            case .cut, .compress, .addToArchive, .createShortcut, .properties, .batchRename, .showInFinder, .flatView: return false
            default: break
            }
        }
        switch self {
        case .cut, .copy, .rename, .delete, .deletePermanent, .compress, .addToArchive, .createShortcut, .properties, .batchRename, .selectNone:
            return selected || self == .properties
        case .newFolder, .newTextDocument, .openTerminal, .selectPattern: return ex.currentDirectory != nil
        case .paste, .pasteShortcut: return ex.currentDirectory != nil && Clipboard.hasFiles
        case .extractArchive: return ex.isInsideArchive || ex.selectedItems.contains { Archives.isArchive($0.url) }
        case .undo: return !ex.undoStack.isEmpty
        case .redo: return !ex.redoStack.isEmpty
        case .back: return ex.tab.canGoBack
        case .forward: return ex.tab.canGoForward
        case .up: return ex.canGoUp
        case .nextTab, .prevTab: return ex.tabs.count > 1
        case .switchPane, .swapPanes: return AppState.shared.activeModel?.dual ?? false
        case .copyToOtherPane, .moveToOtherPane: return selected && AppState.shared.activeModel?.other?.transferTarget != nil
        default: return true
        }
    }
}

// MARK: - Edit menu on the file list

/// With no text field focused, the Edit menu's items reach the window and act
/// on the files.
extension ExplorerWindow {
    private var ex: Explorer? { AppState.shared.explorer(for: self) }

    @objc func cut(_ sender: Any?) { if let ex { Keys.perform(.cut, ex: ex) } }
    @objc func copy(_ sender: Any?) { if let ex { Keys.perform(.copy, ex: ex) } }
    @objc func paste(_ sender: Any?) { if let ex { Keys.perform(.paste, ex: ex) } }
    @objc override func selectAll(_ sender: Any?) { if let ex { Keys.perform(.selectAll, ex: ex) } }

    // Text fields do not implement these two; the window answers for them.
    @objc func undo(_ sender: Any?) {
        if let text = firstResponder as? NSTextView { text.undoManager?.undo() } else if let ex { Keys.perform(.undo, ex: ex) }
    }
    @objc func redo(_ sender: Any?) {
        if let text = firstResponder as? NSTextView { text.undoManager?.redo() } else if let ex { Keys.perform(.redo, ex: ex) }
    }

    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let ours: [Selector] = [#selector(cut(_:)), #selector(copy(_:)), #selector(paste(_:)), #selector(selectAll(_:)),
                                #selector(undo(_:)), #selector(redo(_:))]
        guard let action = item.action, ours.contains(action) else { return super.validateMenuItem(item) }
        guard let ex else { return false }
        if firstResponder is NSTextView { return true }
        guard ex.sheet == nil else { return false }
        switch action {
        case #selector(cut(_:)): return Command.cut.isAvailable(ex)
        case #selector(copy(_:)): return Command.copy.isAvailable(ex)
        case #selector(paste(_:)): return Command.paste.isAvailable(ex)
        case #selector(undo(_:)): return !ex.undoStack.isEmpty
        case #selector(redo(_:)): return !ex.redoStack.isEmpty
        default: return true
        }
    }
}
