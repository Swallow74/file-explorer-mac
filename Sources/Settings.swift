import SwiftUI
import AppKit

// MARK: - Key chords

struct KeyChord: Codable, Hashable {
    /// Physical key code, used for keys whose character changes with Shift.
    var code: UInt16? = nil
    /// Character (lowercased), used for letters.
    var char: String? = nil
    var ctrl = false
    var shift = false
    var alt = false

    init(code: UInt16? = nil, char: String? = nil, ctrl: Bool = false, shift: Bool = false, alt: Bool = false) {
        self.code = code; self.char = char; self.ctrl = ctrl; self.shift = shift; self.alt = alt
    }

    func matches(_ event: NSEvent) -> Bool {
        let f = event.modifierFlags
        guard (f.contains(.command) || f.contains(.control)) == ctrl,
              f.contains(.shift) == shift,
              f.contains(.option) == alt else { return false }
        if let code { return event.keyCode == code }
        if let char { return (event.charactersIgnoringModifiers ?? "").lowercased() == char }
        return false
    }

    static func from(_ event: NSEvent) -> KeyChord {
        let f = event.modifierFlags
        let ctrl = f.contains(.command) || f.contains(.control)
        let shift = f.contains(.shift)
        let alt = f.contains(.option)
        let raw = (event.charactersIgnoringModifiers ?? "").lowercased()
        let isLetter = raw.count == 1 && raw.first!.isLetter
        return isLetter
            ? KeyChord(char: raw, ctrl: ctrl, shift: shift, alt: alt)
            : KeyChord(code: event.keyCode, ctrl: ctrl, shift: shift, alt: alt)
    }

    var display: String {
        var parts: [String] = []
        if ctrl { parts.append("Ctrl") }
        if alt { parts.append("Alt") }
        if shift { parts.append("Shift") }
        parts.append(keyName)
        return parts.joined(separator: "+")
    }

    var keyName: String {
        if let char { return char.uppercased() }
        if let code { return KeyChord.names[code] ?? tr("Key %@", code) }
        return "—"
    }

    static let names: [UInt16: String] = [
        18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8", 25: "9", 29: "0",
        36: "Enter", 48: "Tab", 49: "Space", 51: "Backspace", 53: "Esc", 76: "Enter",
        115: "Home", 116: "Page Up", 117: "Delete", 119: "End", 121: "Page Down",
        123: "Left", 124: "Right", 125: "Down", 126: "Up",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7",
        100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
        27: "-", 24: "=", 33: "[", 30: "]", 41: ";", 39: "'", 43: ",", 47: ".", 44: "/", 50: "`",
    ]

    static let digitCodes: [Int: UInt16] = [1: 18, 2: 19, 3: 20, 4: 21, 5: 23, 6: 22, 7: 26, 8: 28, 9: 25, 0: 29]
}

// MARK: - Commands

enum Command: String, Codable, CaseIterable {
    case copy, cut, paste, pasteShortcut, copyPath
    case undo, redo
    case selectAll, selectNone, invertSelection, selectPattern
    case rename, delete, deletePermanent, newFolder, newTextDocument, compress, createShortcut
    case newTab, closeTab, reopenTab, nextTab, prevTab, newWindow
    case refresh, back, forward, up, focusAddress, focusSearch
    case goHome, goDesktop, goDownloads, goDocuments, goPictures, goMusic, goVideos, goThisPC
    case showDesktop
    case toggleDualPane, switchPane, swapPanes, copyToOtherPane, moveToOtherPane
    case batchRename, compareFolders, connectServer, workspaces, toggleShelf, extractArchive, findDuplicates
    case properties, openTerminal, showInFinder
    case toggleHidden, toggleExtensions, toggleNavPane, toggleDetailsPane, togglePreviewPane
    case flatView, folderSizes, diskUsage
    case fullScreen, openSettings, commandPalette
    case addToArchive
    case viewExtraLarge, viewLarge, viewMedium, viewSmall, viewList, viewDetails, viewTiles, viewContent, viewColumns

    var title: String {
        switch self {
        case .copy: return tr("Copy")
        case .cut: return tr("Cut")
        case .paste: return tr("Paste")
        case .pasteShortcut: return tr("Paste shortcut")
        case .copyPath: return tr("Copy as path")
        case .undo: return tr("Undo")
        case .redo: return tr("Redo")
        case .selectAll: return tr("Select all")
        case .selectNone: return tr("Select none")
        case .invertSelection: return tr("Invert selection")
        case .selectPattern: return tr("Select by pattern")
        case .flatView: return tr("Flat view")
        case .folderSizes: return tr("Folder sizes")
        case .diskUsage: return tr("Disk usage")
        case .findDuplicates: return tr("Find duplicate files")
        case .rename: return tr("Rename")
        case .delete: return tr("Delete (Recycle Bin)")
        case .deletePermanent: return tr("Delete permanently")
        case .newFolder: return tr("New folder")
        case .newTextDocument: return tr("New text document")
        case .compress: return tr("Compress to ZIP")
        case .createShortcut: return tr("Create shortcut")
        case .newTab: return tr("New tab")
        case .closeTab: return tr("Close tab")
        case .reopenTab: return tr("Reopen closed tab")
        case .nextTab: return tr("Next tab")
        case .prevTab: return tr("Previous tab")
        case .newWindow: return tr("New window")
        case .goHome: return tr("Go to Home")
        case .goDesktop: return tr("Go to Desktop folder")
        case .showDesktop: return tr("Show desktop (hide all windows)")
        case .toggleDualPane: return tr("Dual pane")
        case .switchPane: return tr("Switch pane")
        case .swapPanes: return tr("Swap panes")
        case .copyToOtherPane: return tr("Copy to the other pane")
        case .moveToOtherPane: return tr("Move to the other pane")
        case .batchRename: return tr("Rename many items")
        case .compareFolders: return tr("Compare and sync folders")
        case .connectServer: return tr("Connect to server")
        case .workspaces: return tr("Workspaces")
        case .toggleShelf: return tr("Shelf")
        case .extractArchive: return tr("Extract archive")
        case .goDownloads: return tr("Go to Downloads")
        case .goDocuments: return tr("Go to Documents")
        case .goPictures: return tr("Go to Pictures")
        case .goMusic: return tr("Go to Music")
        case .goVideos: return tr("Go to Videos")
        case .goThisPC: return tr("Go to This PC")
        case .refresh: return tr("Refresh")
        case .back: return tr("Back")
        case .forward: return tr("Forward")
        case .up: return tr("Up one level")
        case .focusAddress: return tr("Focus address bar")
        case .focusSearch: return tr("Focus search")
        case .properties: return tr("Properties")
        case .openTerminal: return tr("Open in Terminal")
        case .showInFinder: return tr("Show in Finder")
        case .toggleHidden: return tr("Show hidden items")
        case .toggleExtensions: return tr("Show file name extensions")
        case .toggleNavPane: return tr("Navigation pane")
        case .toggleDetailsPane: return tr("Details pane")
        case .togglePreviewPane: return tr("Preview pane")
        case .fullScreen: return tr("Full screen")
        case .openSettings: return tr("Settings")
        case .viewExtraLarge: return tr("Extra large icons")
        case .viewLarge: return tr("Large icons")
        case .viewMedium: return tr("Medium icons")
        case .viewSmall: return tr("Small icons")
        case .viewList: return tr("List")
        case .viewDetails: return tr("Details")
        case .viewTiles: return tr("Tiles")
        case .viewContent: return tr("Content")
        case .viewColumns: return tr("Columns")
        case .commandPalette: return tr("Command palette")
        case .addToArchive: return tr("Add to archive")
        }
    }

    var group: String {
        switch self {
        case .copy, .cut, .paste, .pasteShortcut, .copyPath, .undo, .redo:
            return "Clipboard"
        case .selectAll, .selectNone, .invertSelection, .selectPattern:
            return "Selection"
        case .rename, .delete, .deletePermanent, .newFolder, .newTextDocument, .compress, .createShortcut, .addToArchive:
            return "Files"
        case .newTab, .closeTab, .reopenTab, .nextTab, .prevTab, .newWindow, .fullScreen, .openSettings, .commandPalette:
            return "Tabs & windows"
        case .refresh, .back, .forward, .up, .focusAddress, .focusSearch, .properties,
             .openTerminal, .showInFinder,
             .goHome, .goDesktop, .goDownloads, .goDocuments, .goPictures,
             .goMusic, .goVideos, .goThisPC:
            return "Navigation"
        case .showDesktop, .toggleDualPane, .switchPane, .swapPanes, .workspaces:
            return "Tabs & windows"
        case .copyToOtherPane, .moveToOtherPane, .batchRename, .extractArchive, .findDuplicates, .diskUsage:
            return "Files"
        case .compareFolders, .connectServer, .toggleShelf:
            return "Navigation"
        default:
            return "View"
        }
    }

    var defaultChords: [KeyChord] {
        func d(_ n: Int) -> UInt16 { KeyChord.digitCodes[n]! }
        switch self {
        case .copy:           return [KeyChord(char: "c", ctrl: true)]
        case .cut:            return [KeyChord(char: "x", ctrl: true)]
        case .paste:          return [KeyChord(char: "v", ctrl: true)]
        case .pasteShortcut:  return [KeyChord(char: "v", ctrl: true, shift: true)]
        case .copyPath:       return [KeyChord(char: "c", ctrl: true, shift: true)]
        case .undo:           return [KeyChord(char: "z", ctrl: true)]
        case .redo:           return [KeyChord(char: "y", ctrl: true), KeyChord(char: "z", ctrl: true, shift: true)]
        case .selectAll:      return [KeyChord(char: "a", ctrl: true)]
        case .selectNone:     return [KeyChord(char: "a", ctrl: true, shift: true)]
        case .invertSelection: return []
        case .selectPattern:  return [KeyChord(char: "g", ctrl: true)]
        case .findDuplicates: return []
        case .flatView:       return [KeyChord(char: "f", ctrl: true, shift: true)]
        case .folderSizes:    return []
        case .diskUsage:      return []
        case .rename:         return [KeyChord(code: 120)]
        case .delete:         return [KeyChord(code: 117), KeyChord(code: 51, ctrl: true)]
        case .deletePermanent: return [KeyChord(code: 117, shift: true), KeyChord(code: 51, ctrl: true, shift: true)]
        case .newFolder:      return [KeyChord(char: "n", ctrl: true, shift: true)]
        case .newTextDocument: return []
        case .compress:       return []
        case .createShortcut: return []
        case .newTab:         return [KeyChord(char: "t", ctrl: true)]
        case .closeTab:       return [KeyChord(char: "w", ctrl: true)]
        case .reopenTab:      return [KeyChord(char: "t", ctrl: true, shift: true)]
        case .nextTab:        return [KeyChord(code: 48, ctrl: true)]
        case .prevTab:        return [KeyChord(code: 48, ctrl: true, shift: true)]
        case .newWindow:      return [KeyChord(char: "n", ctrl: true)]
        case .goHome:         return [KeyChord(char: "h", ctrl: true, shift: true)]
        case .goDesktop:      return [KeyChord(char: "d", ctrl: true, shift: true)]
        case .showDesktop:    return [KeyChord(char: "d", ctrl: true)]
        case .toggleDualPane: return [KeyChord(char: "u", ctrl: true)]
        case .switchPane:     return [KeyChord(code: 48)]
        case .swapPanes:      return [KeyChord(char: "u", ctrl: true, shift: true)]
        case .copyToOtherPane: return []
        case .moveToOtherPane: return []
        case .batchRename:    return [KeyChord(char: "r", ctrl: true, shift: true)]
        case .compareFolders: return []
        case .connectServer:  return [KeyChord(char: "k", ctrl: true)]
        case .workspaces:     return []
        case .toggleShelf:    return [KeyChord(char: "s", ctrl: true, shift: true)]
        case .extractArchive: return []
        case .goDownloads:    return [KeyChord(char: "j", ctrl: true, shift: true)]
        case .goDocuments:    return []
        case .goPictures:     return []
        case .goMusic:        return []
        case .goVideos:       return []
        case .goThisPC:       return []
        case .refresh:        return [KeyChord(code: 96), KeyChord(char: "r", ctrl: true)]
        case .back:           return [KeyChord(code: 123, alt: true), KeyChord(code: 51)]
        case .forward:        return [KeyChord(code: 124, alt: true)]
        case .up:             return [KeyChord(code: 126, alt: true)]
        case .focusAddress:   return [KeyChord(char: "l", ctrl: true), KeyChord(char: "d", alt: true), KeyChord(code: 118)]
        case .focusSearch:    return [KeyChord(char: "f", ctrl: true), KeyChord(char: "e", ctrl: true), KeyChord(code: 99)]
        case .properties:     return [KeyChord(code: 36, alt: true)]
        case .openTerminal:   return []
        case .showInFinder:   return []
        case .toggleHidden:   return [KeyChord(char: "h", ctrl: true)]
        case .toggleExtensions: return []
        case .toggleNavPane:  return []
        case .toggleDetailsPane: return [KeyChord(char: "p", shift: true, alt: true)]
        case .togglePreviewPane: return [KeyChord(char: "p", alt: true)]
        case .fullScreen:     return [KeyChord(code: 103)]
        case .openSettings:   return [KeyChord(char: ",", ctrl: true), KeyChord(code: 43, ctrl: true)]
        case .viewExtraLarge: return [KeyChord(code: d(1), ctrl: true, shift: true)]
        case .viewLarge:      return [KeyChord(code: d(2), ctrl: true, shift: true)]
        case .viewMedium:     return [KeyChord(code: d(3), ctrl: true, shift: true)]
        case .viewSmall:      return [KeyChord(code: d(4), ctrl: true, shift: true)]
        case .viewList:       return [KeyChord(code: d(5), ctrl: true, shift: true)]
        case .viewDetails:    return [KeyChord(code: d(6), ctrl: true, shift: true)]
        case .viewTiles:      return [KeyChord(code: d(7), ctrl: true, shift: true)]
        case .viewContent:    return [KeyChord(code: d(8), ctrl: true, shift: true)]
        case .commandPalette: return [KeyChord(char: "p", ctrl: true, shift: true)]
        case .addToArchive:   return [KeyChord(char: "e", ctrl: true, shift: true)]
        case .viewColumns:    return [KeyChord(code: d(9), ctrl: true, shift: true)]
        }
    }

    static let groups = ["Clipboard", "Selection", "Files", "Navigation", "View", "Tabs & windows"]
}

// MARK: - Folder appearance overrides

struct FolderStyle: Codable, Hashable {
    /// The one azure of the default places and of custom icons with no tint of their
    /// own; also a swatch of the palette. The standard folder stays yellow.
    static let defaultTint = "4CC2FF"

    /// Icon.rawValue, or "folder" for the standard Windows folder.
    var icon: String = "folder"
    /// sRGB hex, e.g. "FFCE44".
    var tint: String = ""

    var iconCase: Icon? { icon == "folder" ? nil : Icon(rawValue: icon) }
    var color: Color? { tint.isEmpty ? nil : Color(hex: tint) }
}

extension Color {
    init(hex: String) {
        let v = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0
        self.init(.sRGB,
                  red: Double((v >> 16) & 0xFF) / 255,
                  green: Double((v >> 8) & 0xFF) / 255,
                  blue: Double(v & 0xFF) / 255,
                  opacity: 1)
    }
}

// MARK: - Theme

enum ThemeMode: String, Codable, CaseIterable {
    case system = "Use system setting"
    case light = "Light"
    case dark = "Dark"

    var label: String { tr(rawValue) }

    var appearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

struct AccentOption: Identifiable, Hashable {
    let id: String
    let name: String
    let dark: String
    let light: String
}

// MARK: - Settings store

final class Settings: ObservableObject {
    static let shared = Settings()
    private let d = Store.defaults

    @Published var theme: ThemeMode { didSet { save(); applyTheme() } }
    /// A language code, or `L10n.system` to follow macOS.
    @Published var language: String { didSet { save(); applyLanguage() } }
    @Published var accentID: String { didSet { save() } }
    @Published var bindings: [String: [KeyChord]] {
        didSet { save(); NotificationCenter.default.post(name: .bindingsChanged, object: nil) }
    }
    @Published var folderStyles: [String: FolderStyle] { didSet { save() } }
    @Published var pinned: [String] { didSet { save() } }
    @Published var hiddenPlaces: Set<String> { didSet { save() } }
    /// The order the user gave the Quick access entries, by path. Empty means
    /// the built-in order: the Windows defaults, then the folders pinned later.
    @Published var quickAccessOrder: [String] { didSet { save() } }

    static var accents: [AccentOption] { [
        AccentOption(id: "blue",    name: tr("Windows blue"), dark: "60CDFF", light: "0067C0"),
        AccentOption(id: "teal",    name: tr("Teal"),         dark: "5FD9CF", light: "00786B"),
        AccentOption(id: "green",   name: tr("Green"),        dark: "6CCB5F", light: "107C10"),
        AccentOption(id: "orange",  name: tr("Orange"),       dark: "FFB556", light: "C2540A"),
        AccentOption(id: "red",     name: tr("Red"),          dark: "FF8A80", light: "C42B1C"),
        AccentOption(id: "pink",    name: tr("Pink"),         dark: "FF9DC4", light: "C1358A"),
        AccentOption(id: "purple",  name: tr("Purple"),       dark: "C9A2FF", light: "6B4BA8"),
        AccentOption(id: "graphite", name: tr("Graphite"),    dark: "C8C8C8", light: "4A4A4A"),
    ] }

    var accent: AccentOption {
        Settings.accents.first { $0.id == accentID } ?? Settings.accents[0]
    }

    private init() {
        theme = ThemeMode(rawValue: d.string(forKey: "theme") ?? "") ?? .system
        // The self-test and the demo compare against English text.
        let env = ProcessInfo.processInfo.environment
        let scripted = env["WINEXP_SELFTEST"] != nil || env["WINEXP_DEMO"] != nil
        let chosen = env["WINEXP_LANG"] ?? (scripted ? "en" : d.string(forKey: "language") ?? L10n.system)
        language = chosen
        L10n.select(chosen)
        accentID = d.string(forKey: "accentID") ?? "blue"
        bindings = Settings.decode([String: [KeyChord]].self, d.data(forKey: "bindings")) ?? [:]
        folderStyles = Settings.decode([String: FolderStyle].self, d.data(forKey: "folderStyles")) ?? [:]
        pinned = d.stringArray(forKey: "pinned") ?? []
        hiddenPlaces = Set(d.stringArray(forKey: "hiddenPlaces") ?? [])
        quickAccessOrder = d.stringArray(forKey: "quickAccessOrder") ?? []
    }

    private static func decode<T: Decodable>(_ type: T.Type, _ data: Data?) -> T? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private func save() {
        d.set(theme.rawValue, forKey: "theme")
        d.set(language, forKey: "language")
        d.set(accentID, forKey: "accentID")
        d.set(try? JSONEncoder().encode(bindings), forKey: "bindings")
        d.set(try? JSONEncoder().encode(folderStyles), forKey: "folderStyles")
        d.set(pinned, forKey: "pinned")
        d.set(Array(hiddenPlaces), forKey: "hiddenPlaces")
        d.set(quickAccessOrder, forKey: "quickAccessOrder")
    }

    func applyTheme() {
        NSApp.appearance = theme.appearance
    }

    func applyLanguage() {
        L10n.select(language)
        // System panels (Open, Save…) pick their language at launch.
        if d === UserDefaults.standard {
            if language == L10n.system { d.removeObject(forKey: "AppleLanguages") }
            else { d.set([L10n.code], forKey: "AppleLanguages") }
        }
        NotificationCenter.default.post(name: .languageChanged, object: nil)
    }

    // MARK: Shortcuts

    func chords(for command: Command) -> [KeyChord] {
        bindings[command.rawValue] ?? command.defaultChords
    }

    func display(for command: Command) -> String? {
        chords(for: command).first?.display
    }

    func command(for event: NSEvent) -> Command? {
        for c in Command.allCases where chords(for: c).contains(where: { $0.matches(event) }) {
            return c
        }
        return nil
    }

    /// Any other command whose binding would swallow this chord's key events.
    /// The runtime resolves bindings through matches(), which is broader than
    /// equality (Cmd and Ctrl are one modifier, code chords match by keyCode,
    /// char chords by character) — conflicts have to be judged the same way,
    /// or a re-bind silently shadows an existing binding.
    private func collides(_ a: KeyChord, _ b: KeyChord) -> Bool {
        a.ctrl == b.ctrl && a.shift == b.shift && a.alt == b.alt &&
            ((a.code != nil && a.code == b.code) || (a.char != nil && a.char == b.char))
    }

    func conflict(for chord: KeyChord, excluding command: Command) -> Command? {
        Command.allCases.first { $0 != command && chords(for: $0).contains(where: { collides($0, chord) }) }
    }

    func setChord(_ chord: KeyChord, for command: Command) {
        if let other = conflict(for: chord, excluding: command) {
            var otherChords = chords(for: other)
            otherChords.removeAll { collides($0, chord) }
            bindings[other.rawValue] = otherChords
        }
        bindings[command.rawValue] = [chord]
    }

    func resetChords(for command: Command) {
        bindings.removeValue(forKey: command.rawValue)
    }

    func resetAllChords() { bindings = [:] }

    var customisedCommands: [Command] {
        Command.allCases.filter { bindings[$0.rawValue] != nil }
    }

    // MARK: Folder styles

    func style(for url: URL) -> FolderStyle? { folderStyles[url.path] }

    func setStyle(_ style: FolderStyle?, for url: URL) {
        if let style { folderStyles[url.path] = style }
        else { folderStyles.removeValue(forKey: url.path) }
    }

    // MARK: Pinning

    func isPinned(_ url: URL) -> Bool {
        pinned.contains(url.path) || Places.defaultPinnedPaths.contains(Places.realPath(url))
    }

    func pin(_ url: URL) {
        guard !pinned.contains(url.path) else { return }
        hiddenPlaces.remove(url.path)
        pinned.append(url.path)
    }

    func unpin(_ url: URL) {
        pinned.removeAll { $0 == url.path }
        if Places.defaultPinnedPaths.contains(url.path) { hiddenPlaces.insert(url.path) }
    }

    func togglePin(_ url: URL) {
        if isPinned(url) && !hiddenPlaces.contains(url.path) { unpin(url) } else { pin(url) }
    }

    // MARK: Quick access order

    /// Sorts the Quick access entries the way the user arranged them. Entries
    /// with no saved position keep their natural order and go last.
    func sortedByUserOrder(_ list: [Place]) -> [Place] {
        guard !quickAccessOrder.isEmpty else { return list }
        var rank: [String: Int] = [:]
        for (i, path) in quickAccessOrder.enumerated() { rank[path] = i }
        func position(_ place: Place) -> Int? {
            guard let path = place.url?.path else { return nil }
            return rank[path]
        }
        let arranged = list.filter { position($0) != nil }
            .sorted { (position($0) ?? 0) < (position($1) ?? 0) }
        let rest = list.filter { position($0) == nil }
        return arranged + rest
    }

    /// Moves a Quick access entry just before another one, the way dragging
    /// one onto the other does.
    func moveQuickAccess(from path: String, to destination: String) {
        guard path != destination else { return }
        var list = Places.quickAccess
        guard let from = list.firstIndex(where: { $0.url?.path == path }),
              let to = list.firstIndex(where: { $0.url?.path == destination }) else { return }
        let entry = list.remove(at: from)
        // Removing the entry shifted the target when it came before it.
        list.insert(entry, at: from < to ? to - 1 : to)
        storeQuickAccessOrder(list)
    }

    /// Moves a Quick access entry one place up or down.
    func moveQuickAccess(_ path: String, by offset: Int) {
        var list = Places.quickAccess
        guard let i = list.firstIndex(where: { $0.url?.path == path }) else { return }
        let j = i + offset
        guard j >= 0, j < list.count else { return }
        list.swapAt(i, j)
        storeQuickAccessOrder(list)
    }

    /// Stores the order the user arranged. The entries that are not visible
    /// (unpinned) keep their slot, so pinning them again brings them back
    /// where they were.
    private func storeQuickAccessOrder(_ list: [Place]) {
        let visible = list.compactMap { $0.url?.path }
        let shown = Set(visible)
        // The hidden paths stay where they are and the visible ones slide into
        // the order the user just gave them; new pins go at the end.
        var merged: [String] = []
        var next = visible.makeIterator()
        var placed = 0
        for path in quickAccessOrder {
            if shown.contains(path) {
                if let p = next.next() { merged.append(p); placed += 1 }
            } else {
                merged.append(path)
            }
        }
        merged.append(contentsOf: visible.dropFirst(placed))
        quickAccessOrder = merged
    }
}

extension Notification.Name {
    static let languageChanged = Notification.Name("winexp.languageChanged")
}

extension Notification.Name {
    static let bindingsChanged = Notification.Name("winexp.bindings")
}
