import SwiftUI
import AppKit

// MARK: - Locations

enum Location: Hashable {
    case home
    case gallery
    case thisPC
    case network
    /// One network host (key from `NetHost.key`): the shares it offers.
    case networkHost(String)
    case folder(URL)
    case recycleBin
    /// Browsing inside an archive: the archive file, and the path within it.
    case archive(URL, String)
    /// A folder on an SSH server ("user@host:port"); "" is the home folder.
    case sftp(String, String)

    var isNetworkPage: Bool {
        switch self {
        case .network, .networkHost: return true
        default: return false
        }
    }

    var url: URL? {
        switch self {
        case .folder(let u): return u
        case .archive, .sftp: return nil
        case .gallery: return Places.pictures
        case .network: return URL(fileURLWithPath: "/Volumes")
        case .recycleBin: return Places.trash
        default: return nil
        }
    }

    /// Language-independent name for the special places, for storing.
    var stableName: String {
        switch self {
        case .home: return "Home"
        case .gallery: return "Gallery"
        case .thisPC: return "This PC"
        case .network: return "Network"
        case .networkHost(let key): return "Network/" + key
        case .recycleBin: return "Recycle Bin"
        case .sftp(let server, let path): return SFTP.address(server, path)
        default: return title
        }
    }

    var title: String {
        switch self {
        case .home: return tr("Home")
        case .gallery: return tr("Gallery")
        case .thisPC: return tr("This PC")
        case .network: return tr("Network")
        case .networkHost(let key): return NetworkHosts.shared.name(forKey: key)
        case .recycleBin: return tr("Recycle Bin")
        case .folder(let u): return Places.displayName(for: u)
        case .archive(let archive, let inner):
            return inner.isEmpty ? archive.lastPathComponent
                                 : String(inner.split(separator: "/").last ?? "")
        case .sftp(let server, let path): return path.isEmpty || path == "/" ? server : (path as NSString).lastPathComponent
        }
    }

    var icon: Icon {
        switch self {
        case .home: return .home
        case .gallery: return .gallery
        case .thisPC: return .thisPC
        case .network, .networkHost: return .network
        case .recycleBin: return .recycleBin
        case .folder(let u): return Places.icon(for: u)
        case .archive: return .compress
        case .sftp: return .network
        }
    }
}

// MARK: - Tab

struct TabState: Identifiable {
    let id = UUID()
    var history: [Location] = [.home]
    var index: Int = 0
    var items: [FileItem] = []
    var selection: Set<String> = []
    var anchor: String? = nil
    var lead: String? = nil
    var search: String = ""
    var searching: Bool = false
    /// All a search has found, before the type filter; `items` is what shows.
    var found: [FileItem] = []
    var editing: String? = nil
    var scrollTarget: String? = nil
    /// The folder shown flattened; flat view ends as soon as the tab leaves it.
    var flatRoot: URL? = nil
    /// Set when the folder could not be read at all.
    var issue: LoadIssue? = nil

    var location: Location { history[min(index, history.count - 1)] }
    var canGoBack: Bool { index > 0 }
    var canGoForward: Bool { index < history.count - 1 }
    var title: String { location.title }
}

// MARK: - Clipboard

enum Clipboard {
    static let cutType = NSPasteboard.PasteboardType("com.winexplorer.cut")
    private(set) static var cutPaths: Set<String> = []

    static func copy(_ urls: [URL]) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(urls as [NSPasteboardWriting])
        cutPaths = []
    }

    static func cut(_ urls: [URL]) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(urls as [NSPasteboardWriting])
        pb.setString("1", forType: cutType)
        cutPaths = Set(urls.map(\.path))
    }

    static var urls: [URL] {
        let pb = NSPasteboard.general
        let objs = pb.readObjects(forClasses: [NSURL.self],
                                  options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return objs ?? []
    }

    static var isCut: Bool { NSPasteboard.general.string(forType: cutType) == "1" }
    static var hasFiles: Bool { !urls.isEmpty }

    static func clearCut() {
        cutPaths = []
        NSPasteboard.general.clearContents()
    }
}

// MARK: - Undo

enum UndoAction {
    case rename(from: URL, to: URL)
    case move(items: [(from: URL, to: URL)])
    case create(url: URL)
    case trash(items: [(original: URL, trashed: URL)])
    case copy(created: [URL])
    /// Several steps that count as one, in the order they happened.
    case batch([UndoAction])

    var label: String {
        switch self {
        case .rename: return tr("Rename")
        case .move: return tr("Move")
        case .create: return tr("New")
        case .trash: return tr("Delete")
        case .copy: return tr("Copy")
        case .batch(let steps): return steps.last?.label ?? ""
        }
    }

    /// The items an action touched, as they were and as they are.
    var urls: [URL] {
        switch self {
        case .rename(let from, let to): return [from, to]
        case .move(let items): return items.flatMap { [$0.from, $0.to] }
        case .create(let url): return [url]
        case .trash(let items): return items.flatMap { [$0.original, $0.trashed] }
        case .copy(let created): return created
        case .batch(let steps): return steps.flatMap(\.urls)
        }
    }

    /// Carries out the opposite of this action. Returns the action that would
    /// undo *that* — so undo and redo are the same operation, run from one
    /// stack to the other — covering only what really went through.
    func invert() -> (inverse: UndoAction?, failures: Int) {
        func back(_ from: URL, _ to: URL) -> Bool {
            // The folder may be gone too: a merged move removes it once empty.
            try? Ops.fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            return (try? Ops.fm.moveItem(at: from, to: to)) != nil
        }
        switch self {
        case .rename(let from, let to):
            let done = (try? Ops.rename(to, to: from.lastPathComponent)) != nil
            return done ? (.rename(from: to, to: from), 0) : (nil, 1)
        case .move(let items):
            let done = items.reversed().filter { back($0.to, $0.from) }
            return (done.isEmpty ? nil : .move(items: done.map { ($0.to, $0.from) }), items.count - done.count)
        case .create(let url):
            // Trashed with everything put inside it since, so redo brings the
            // same contents back rather than an empty item.
            let trashed = Ops.trash([url])
            return (trashed.isEmpty ? nil : .trash(items: trashed), 1 - trashed.count)
        case .copy(let created):
            let trashed = Ops.trash(created)
            return (trashed.isEmpty ? nil : .trash(items: trashed), created.count - trashed.count)
        case .trash(let items):
            let done = items.reversed().filter { back($0.trashed, $0.original) }
            return (done.isEmpty ? nil : .copy(created: done.map(\.original)), items.count - done.count)
        case .batch(let steps):
            var inverses: [UndoAction] = [], failures = 0
            for step in steps.reversed() {
                let r = step.invert()
                if let i = r.inverse { inverses.append(i) }
                failures += r.failures
            }
            return (inverses.isEmpty ? nil : .batch(inverses), failures)
        }
    }

    /// One step for everything a transfer did, or nil if it did nothing.
    init?(_ job: TransferJob) {
        var steps: [UndoAction] = []
        if !job.replaced.isEmpty { steps.append(.trash(items: job.replaced)) }
        if !job.created.isEmpty { steps.append(.copy(created: job.created)) }
        if !job.moved.isEmpty { steps.append(.move(items: job.moved)) }
        guard let first = steps.first else { return nil }
        self = steps.count == 1 ? first : .batch(steps)
    }
}

// MARK: - File operations

/// Pending "Replace or Skip Files" question; `resolve` runs the transfer.
struct ConflictPrompt {
    let id = UUID()
    let kind: TransferJob.Kind
    let total: Int
    let clashes: [URL]
    let destination: URL
    /// The answer for all of them, plus any given item by item (by source path).
    let resolve: (TransferJob.Conflict, [String: TransferJob.Conflict]) -> Void
}

enum Ops {
    static let fm = FileManager.default

    /// A mounted volume other than the startup disk, i.e. something Windows
    /// would offer "Eject" on.
    static func isEjectable(_ url: URL) -> Bool {
        let p = url.standardizedFileURL.path
        return p != "/" && RemoteServers.mountedVolumes().contains { $0.standardizedFileURL.path == p }
    }

    /// Windows-style conflict naming: "name - Copy", "name - Copy (2)", ...
    static func uniqueURL(for name: String, in dir: URL, copySuffix: Bool) -> URL {
        var candidate = dir.appendingPathComponent(name)
        guard fm.fileExists(atPath: candidate.path) else { return candidate }
        let stem = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        func build(_ s: String) -> URL {
            dir.appendingPathComponent(ext.isEmpty ? s : "\(s).\(ext)")
        }
        if copySuffix {
            candidate = build("\(stem) - Copy")
            if !fm.fileExists(atPath: candidate.path) { return candidate }
            var n = 2
            while true {
                candidate = build("\(stem) - Copy (\(n))")
                if !fm.fileExists(atPath: candidate.path) { return candidate }
                n += 1
            }
        } else {
            var n = 2
            while true {
                candidate = build("\(stem) (\(n))")
                if !fm.fileExists(atPath: candidate.path) { return candidate }
                n += 1
            }
        }
    }

    static func trash(_ urls: [URL]) -> [(original: URL, trashed: URL)] {
        var out: [(URL, URL)] = []
        for u in urls {
            var resulting: NSURL?
            do {
                try fm.trashItem(at: u, resultingItemURL: &resulting)
                if let r = resulting as URL? { out.append((u, r)) }
            } catch { NSSound.beep() }
        }
        TrashLog.record(out)
        return out
    }

    /// Deletes through a file coordinator, which iCloud Drive and other File
    /// Provider folders require; returns the first error so the caller can show it.
    @discardableResult
    static func deleteForever(_ urls: [URL]) -> Error? {
        var firstError: Error?
        for u in urls {
            var coordError: NSError?
            var removeError: Error?
            NSFileCoordinator(filePresenter: nil).coordinate(
                writingItemAt: u, options: .forDeleting, error: &coordError
            ) { target in
                do { try fm.removeItem(at: target) } catch { removeError = error }
            }
            if firstError == nil { firstError = removeError ?? coordError }
        }
        return firstError
    }

    static func newFolder(in dir: URL, name: String = tr("New folder")) throws -> URL {
        let url = uniqueURL(for: name, in: dir, copySuffix: false)
        try fm.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    static func newFile(in dir: URL, name: String, contents: Data = Data()) throws -> URL {
        guard isValidName(name) else { throw CocoaError(.fileWriteInvalidFileName) }
        let url = uniqueURL(for: name, in: dir, copySuffix: false)
        guard fm.createFile(atPath: url.path, contents: contents) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return url
    }

    /// Names the filesystem cannot hold: `/` would be read as a path
    /// separator and `.`/`..` as traversal, silently moving the item out of
    /// its folder via `moveItem`'s path resolution.
    static func isValidName(_ name: String) -> Bool {
        !name.isEmpty && !name.contains("/") && name != "." && name != ".."
    }

    static func rename(_ url: URL, to newName: String) throws -> URL {
        guard isValidName(newName) else { throw CocoaError(.fileWriteInvalidFileName) }
        let dest = url.deletingLastPathComponent().appendingPathComponent(newName)
        if dest.path == url.path { return url }
        // A different item already has that name (a case-only change of the
        // same file is not a clash): say so, instead of a bogus "not valid".
        if fm.fileExists(atPath: dest.path),
           url.lastPathComponent.caseInsensitiveCompare(newName) != .orderedSame {
            throw CocoaError(.fileWriteFileExists)
        }
        try fm.moveItem(at: url, to: dest)
        return dest
    }

    static func makeShortcut(for urls: [URL], in dir: URL) {
        for u in urls {
            let name = "\(u.deletingPathExtension().lastPathComponent) - Shortcut"
            let dest = uniqueURL(for: name, in: dir, copySuffix: false)
            try? fm.createSymbolicLink(at: dest, withDestinationURL: u)
        }
    }

    /// Recursive size. `progress` gets the running totals a few times a second;
    /// returning false from it stops the walk.
    static func folderSize(_ url: URL, progress: (((bytes: Int64, files: Int, folders: Int)) -> Bool)? = nil)
        -> (bytes: Int64, files: Int, folders: Int) {
        var bytes: Int64 = 0, files = 0, folders = 0
        var lastReport = Date()
        // The enumerator refuses a root that is itself a symlink.
        let e = fm.enumerator(at: url.resolvingSymlinksInPath(), includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey],
                              options: [], errorHandler: { _, _ in true })
        while let u = e?.nextObject() as? URL {
            let v = try? u.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
            if v?.isDirectory == true { folders += 1 }
            else { files += 1; bytes += Int64(v?.fileSize ?? 0) }
            if let progress, Date().timeIntervalSince(lastReport) > 0.25 {
                lastReport = Date()
                if !progress((bytes, files, folders)) { break }
            }
        }
        return (bytes, files, folders)
    }
}

// MARK: - Model

final class Explorer: ObservableObject {
    @Published var tabs: [TabState] = [TabState()]
    @Published var active: Int = 0
    @Published var addressEditing = false
    @Published var addressText = ""
    @Published var statusMessage: String? = nil
    @Published var recentFiles: [FileItem] = []
    @Published var undoStack: [UndoAction] = []
    @Published var redoStack: [UndoAction] = []
    @Published var sheet: SheetKind? = nil
    @Published var navExpanded: Set<String> = ["thispc"]
    @Published var filterKind: String? = nil
    @Published var collapsedGroups: Set<String> = []
    /// True while a search is still walking the folder.
    @Published var searchRunning = false
    /// Room left on the volume on screen, for the status bar.
    @Published private(set) var freeSpace: Int64?
    /// View mode, sort and grouping of the folder on screen (see FolderViews).
    @Published private(set) var layout = ViewLayout.standard
    /// Tab whose remote-folder listing is running in the background; the
    /// file area overlays an hourglass while it is the one on screen.
    @Published var waitingTab: UUID? = nil
    /// Bumped by every reload: a slow listing (a NAS waking up) that lands
    /// after a newer one must not overwrite it with an older snapshot.
    private var loadGen = 0
    private var wakeObservers: [NSObjectProtocol] = []

    var waitingOnCurrentTab: Bool { waitingTab == tab.id }

    /// Identity of the file area's scroll view: a new folder (or tab) gets a
    /// fresh one, scrolled to the top. Reusing it kept the old offset, so a
    /// short folder opened from the bottom of a long one showed up blank.
    var scrollKey: [AnyHashable] { [tab.id, tab.location] }

    struct ItemGroup: Identifiable {
        let title: String
        let items: [FileItem]
        var id: String { title }
    }

    /// The items as the file area lays them out: one untitled group when
    /// grouping is off, otherwise Windows' buckets in their own order.
    var displayGroups: [ItemGroup] {
        let mode = groupBy
        let items = tab.items
        guard mode != "(None)", !items.isEmpty else { return [ItemGroup(title: "", items: items)] }
        let buckets = Dictionary(grouping: items) { Grouping.key($0, by: mode) }
        return Grouping.ordered(Set(buckets.keys), by: mode)
            .map { ItemGroup(title: $0, items: buckets[$0] ?? []) }
    }

    func toggleGroup(_ title: String) {
        if collapsedGroups.contains(title) { collapsedGroups.remove(title) }
        else { collapsedGroups.insert(title) }
    }

    enum SheetKind: Identifiable {
        case properties([FileItem])
        case confirmDelete([FileItem], permanent: Bool)
        case error(String)
        case settings
        case folderIcon(FileItem)
        case batchRename([FileItem])
        case compare
        case connectServer
        case workspaces
        case conflicts(ConflictPrompt)
        case transferFailed(TransferJob)
        case message(title: String, text: String)
        case palette
        case compress([URL])
        case password(PasswordPrompt)
        case diskUsage(URL?)
        case selectPattern
        case duplicates
        var id: String {
            switch self {
            case .properties(let i): return "props-\(i.count)-\(i.first?.id ?? "")"
            case .confirmDelete(let i, let p): return "del-\(p)-\(i.count)"
            case .error(let m): return "err-\(m)"
            case .settings: return "settings"
            case .folderIcon(let i): return "icon-\(i.id)"
            case .batchRename(let i): return "rename-\(i.count)"
            case .compare: return "compare"
            case .connectServer: return "connect"
            case .workspaces: return "workspaces"
            case .conflicts(let c): return "conflicts-\(c.id)"
            case .transferFailed(let j): return "failed-\(j.id)"
            case .message(let t, _): return "message-\(t)"
            case .palette: return "palette"
            case .compress: return "compress"
            case .password(let p): return "password-\(p.id)"
            case .selectPattern: return "pattern"
            case .duplicates: return "duplicates"
            case .diskUsage(let u): return "du-\(u?.path ?? "")"
            }
        }
    }

    let prefs = Prefs.shared
    /// Called whenever the user drives this pane, so the window can make it active.
    var onInteract: (() -> Void)?
    var searchWork: DispatchWorkItem?
    private var watcher: DirectoryWatcher?
    /// The network folder whose latest listing has not come back yet.
    private var listing: (gen: Int, url: URL)?

    var tab: TabState {
        get { tabs[min(active, tabs.count - 1)] }
        set { tabs[min(active, tabs.count - 1)] = newValue }
    }

    init() {
        reload()
        loadRecents()
        // The folder watcher misses whatever changed while the Mac slept or
        // the app sat unused: a NAS that dropped its SMB session (or a drive
        // remounted) leaves the watcher on a dead vnode, silent for good. So
        // coming back to the app — or the Mac waking — lists the folder again.
        let refresh: (Notification) -> Void = { [weak self] _ in
            guard let self, self.tab.editing == nil, !self.tab.searching else { return }
            self.reload(quiet: true)
            self.loadRecents()
        }
        wakeObservers = [
            NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main, using: refresh),
            NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification, object: nil, queue: .main, using: refresh),
            NotificationCenter.default.addObserver(
                forName: FolderSizes.changed, object: nil, queue: .main) { [weak self] _ in
                guard let self, self.prefs.folderSizes, self.sortKey == .size, !self.tab.searching else { return }
                self.resort()
            },
            NotificationCenter.default.addObserver(
                forName: FolderViews.changed, object: nil, queue: .main) { [weak self] _ in
                self?.setLayout(.standard)
            },
        ]
    }

    deinit {
        wakeObservers.forEach {
            NotificationCenter.default.removeObserver($0)
            NSWorkspace.shared.notificationCenter.removeObserver($0)
        }
    }

    // MARK: Loading

    /// `quiet`: a background refresh of the folder already on screen — no
    /// hourglass over it while a network listing runs.
    func reload(quiet: Bool = false) {
        // A server that is off keeps its listing pending for minutes: coming
        // back to the app must not stack another blocked thread on it.
        if quiet, let listing, listing.gen == loadGen, tab.location == .folder(listing.url) { return }
        NavCache.shared.clear()
        let loc = tab.location
        setLayout(FolderViews.layout(for: loc))
        loadGen += 1
        // The folder's own listing must not take the place of the results.
        if tab.searching { waitingTab = nil; refreshResults(); measureFreeSpace(); return }
        let gen = loadGen
        // Listing an archive spawns bsdtar, which can take seconds on a large
        // archive, so it runs off the main thread. So does any folder on a
        // network volume: a sleeping NAS can take over a minute to list, and
        // reading it on the main thread froze the whole window. The old
        // content stays up behind the hourglass overlay until the new
        // listing lands.
        if case .archive(let archive, let inner) = loc {
            let tabID = tab.id
            waitingTab = nil
            var t = tab
            t.items = []
            tab = t
            DispatchQueue.global(qos: .userInitiated).async {
                let children = Archives.children(of: archive, at: inner)
                DispatchQueue.main.async { self.apply(children, toTab: tabID, expecting: loc, gen: gen) }
            }
            return
        }
        if case .sftp(let server, let path) = loc {
            let tabID = tab.id, showHidden = prefs.showHidden
            if !quiet { waitingTab = tabID }
            DispatchQueue.global(qos: .userInitiated).async {
                let result = Result { try SFTP.list(server, path, showHidden: showHidden) }
                DispatchQueue.main.async {
                    if self.waitingTab == tabID, gen == self.loadGen { self.waitingTab = nil }
                    switch result {
                    case .failure(let error):
                        self.apply([], toTab: tabID, expecting: loc, gen: gen, issue: .failed(error.localizedDescription))
                    case .success(let listing):
                        // The home folder has a name once we are in it.
                        let here = Location.sftp(server, listing.path)
                        if path.isEmpty, gen == self.loadGen, let i = self.tabs.firstIndex(where: { $0.id == tabID }), self.tabs[i].location == loc {
                            self.tabs[i].history[self.tabs[i].index] = here
                        }
                        self.apply(listing.items, toTab: tabID, expecting: path.isEmpty ? here : loc, gen: gen)
                    }
                }
            }
            return
        }
        if case .folder(let url) = loc, isFlat {
            let tabID = tab.id
            let showHidden = prefs.showHidden
            if !quiet { waitingTab = tabID }
            DispatchQueue.global(qos: .userInitiated).async {
                let children = Loader.flatContents(of: url, showHidden: showHidden)
                DispatchQueue.main.async {
                    if self.waitingTab == tabID, gen == self.loadGen { self.waitingTab = nil }
                    self.apply(children, toTab: tabID, expecting: loc, gen: gen)
                }
            }
            return
        }
        if case .folder(let url) = loc, Loader.isRemote(url) {
            let tabID = tab.id
            let showHidden = prefs.showHidden
            if !quiet { waitingTab = tabID }
            listing = (gen, url)
            // SMB can wait forever for a server that is off. Say so after a
            // while; if it was only asleep, the listing still lands here.
            if !quiet {
                DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
                    guard let self, self.listing?.gen == gen, gen == self.loadGen,
                          let i = self.tabs.firstIndex(where: { $0.id == tabID }), self.tabs[i].location == loc else { return }
                    if self.waitingTab == tabID { self.waitingTab = nil }
                    self.tabs[i].items = []
                    self.tabs[i].issue = .missing
                }
            }
            DispatchQueue.global(qos: .userInitiated).async {
                let children = Loader.contents(of: url, showHidden: showHidden)
                let issue = children.isEmpty ? LoadIssue.check(url) : nil
                DispatchQueue.main.async {
                    if self.listing?.gen == gen { self.listing = nil }
                    if self.waitingTab == tabID, gen == self.loadGen { self.waitingTab = nil }
                    self.apply(children, toTab: tabID, expecting: loc, gen: gen, issue: issue)
                }
            }
            return
        }
        waitingTab = nil
        var items: [FileItem] = []
        switch loc {
        case .home:
            items = []
        case .thisPC:
            items = Loader.volumes()
        case .gallery:
            items = Loader.contents(of: Places.pictures, showHidden: prefs.showHidden)
                .filter { $0.isDirectory || $0.kind == .image || $0.kind == .video }
        case .network, .networkHost:
            items = []  // NetworkHosts gathers its own data off the main thread
        case .recycleBin:
            items = Loader.contents(of: Places.trash, showHidden: prefs.showHidden)
        case .folder(let url):
            items = Loader.contents(of: url, showHidden: prefs.showHidden)
        case .archive, .sftp:
            break  // handled above
        }
        let issue = items.isEmpty ? loc.url.flatMap(LoadIssue.check) : nil
        apply(items, toTab: tab.id, expecting: loc, gen: gen, issue: issue)
    }

    /// Filters, sorts and installs a freshly listed set of items, unless the
    /// tab has moved on to another location in the meantime.
    private func apply(_ raw: [FileItem], toTab id: UUID, expecting loc: Location, gen: Int,
                       issue: LoadIssue? = nil) {
        guard gen == loadGen,
              let i = tabs.firstIndex(where: { $0.id == id }), tabs[i].location == loc, !tabs[i].searching else { return }
        var items = raw
        if let f = filterKind { items = items.filter { Self.matchesFilter($0, f) } }
        items = Loader.sort(items, by: sortKey, ascending: sortAscending)
        tabs[i].items = items
        tabs[i].issue = issue
        // Prune via a Set: a select-all in a 20k-folder scanning its
        // selection against every row was quadratic work on the main thread.
        let ids = Set(items.map(\.id))
        tabs[i].selection = tabs[i].selection.filter { ids.contains($0) }
        if tabs[i].id == tab.id { watchCurrentFolder(); settleReveal(); measureFreeSpace() }
    }

    private func measureFreeSpace() {
        guard let url = currentDirectory else { freeSpace = nil; return }
        let id = tab.id
        DispatchQueue.global(qos: .utility).async {
            let free = Transfers.freeSpace(url)
            DispatchQueue.main.async { if self.tab.id == id, self.currentDirectory == url { self.freeSpace = free } }
        }
    }

    /// Installs the view of the folder on screen, re-sorting if that changed.
    func setLayout(_ next: ViewLayout) {
        guard next != layout else { return }
        let sorting = next.sort != layout.sort || next.ascending != layout.ascending
        if next.group != layout.group { collapsedGroups.removeAll() }
        layout = next
        if sorting { resort() }
    }

    func resort() {
        tab.items = Loader.sort(tab.items, by: sortKey, ascending: sortAscending)
    }

    /// Re-list a tab that is not on screen. Network folders are listed off
    /// the main thread — a sleeping share answers a `contentsOfDirectory`
    /// with minutes of blocking, and a paste or undo landing in a background
    /// tab must not freeze every visible pane while it waits.
    private func refreshTab(id: UUID) {
        guard let i = tabs.firstIndex(where: { $0.id == id }) else { return }
        if i == active { reload(); return }
        let loc = tabs[i].location
        let showHidden = prefs.showHidden
        switch loc {
        case .folder(let url):
            if Loader.isRemote(url) {
                DispatchQueue.global(qos: .userInitiated).async {
                    let children = Loader.contents(of: url, showHidden: showHidden)
                    DispatchQueue.main.async {
                        self.apply(children, toTab: id, expecting: loc, gen: self.loadGen)
                    }
                }
            } else {
                apply(Loader.contents(of: url, showHidden: showHidden), toTab: id, expecting: loc, gen: loadGen)
            }
        default:
            break  // special pages build their own content
        }
    }

    private func watchCurrentFolder() {
        watcher = nil
        // This PC and Home list mounted drives: watch /Volumes too, so a
        // USB stick pulled out while the page is open disappears instead
        // of staying as a ghost until the next navigation.
        let url = tab.location.url ?? (tab.location == .thisPC || tab.location == .home
            ? URL(fileURLWithPath: "/Volumes") : nil)
        guard let url else { return }
        let make: () -> DirectoryWatcher? = {
            DirectoryWatcher(url: url) { [weak self] in
                guard let self else { return }
                if self.tab.editing == nil && !self.tab.searching { self.reload() }
            }
        }
        guard Loader.isRemote(url) else { watcher = make(); return }
        // `open()` on a sleeping network share can block uninterruptibly for
        // minutes — build the watcher off the main thread and attach it only
        // if this folder is still the one on screen.
        let path = url.path
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let w = make() else { return }
            DispatchQueue.main.async {
                guard let self, self.tab.location.url?.path == path else { return }
                self.watcher = w
            }
        }
    }

    func loadRecents() {
        // Skipped in tests so the scan doesn't trigger folder-access prompts.
        if ProcessInfo.processInfo.environment["WINEXP_NORECENTS"] != nil { return }
        DispatchQueue.global(qos: .utility).async {
            var pool: [FileItem] = []
            for dir in [Places.downloads, Places.desktop, Places.documents, Places.pictures] {
                pool += Loader.contents(of: dir, showHidden: false).filter { !$0.isDirectory }
            }
            let screenshots = Places.pictures.appendingPathComponent("Screenshots")
            pool += Loader.contents(of: screenshots, showHidden: false).filter { !$0.isDirectory }
            let top = pool.sorted { $0.modified > $1.modified }.prefix(20)
            DispatchQueue.main.async { self.recentFiles = Array(top) }
        }
    }

    // MARK: Navigation

    func go(to loc: Location, newTab: Bool = false) {
        onInteract?()
        if newTab { openTab(loc); return }
        var t = tab
        if t.index < t.history.count - 1 {
            t.history.removeSubrange((t.index + 1)...)
        }
        if t.history.last != loc {
            t.history.append(loc)
            t.index = t.history.count - 1
        }
        t.selection = []
        t.search = ""
        t.searching = false
        t.editing = nil
        t.scrollTarget = nil
        tab = t
        pendingReveal = nil
        reload()
    }

    func go(to url: URL, newTab: Bool = false) { go(to: .folder(url), newTab: newTab) }

    func duplicateTab(_ i: Int) {
        guard tabs.indices.contains(i) else { return }
        openTab(tabs[i].location)
    }

    /// Paste into another tab's folder without leaving the current one.
    /// The transfer lands through the same background queue, keeps undo in
    /// the starting pane, refreshes the destination tab even when it is not
    /// the visible one, and honours the cut marker on the clipboard.
    func paste(toTabAt i: Int) {
        guard tabs.indices.contains(i) else { NSSound.beep(); return }
        let urls = Clipboard.urls
        guard !urls.isEmpty else { NSSound.beep(); return }
        let cutting = Clipboard.isCut
        drop(toTabAt: i, urls: urls, move: cutting, clearCutOnLand: cutting)
    }

    /// A drag that lands on a tab drops its files into that tab's folder,
    /// whether or not the tab is showing. Spring-loaded tabs without the
    /// hover timer: one gesture, explicit target.
    func drop(toTabAt i: Int, urls: [URL], move: Bool, clearCutOnLand: Bool = false) {
        guard tabs.indices.contains(i), case .folder(let dir) = tabs[i].location else {
            NSSound.beep(); return
        }
        let destTab = tabs[i].id, destLoc = tabs[i].location
        let kind: TransferJob.Kind = move ? .move : .copy
        resolveConflicts(kind: kind, sources: urls, in: dir) { [weak self] policy, decisions in
            TransferQueue.shared.enqueue(kind: kind, sources: urls, to: dir, conflict: policy,
                                         decisions: decisions) { job in
                guard let self else { return }
                if self.settle(job), clearCutOnLand { Clipboard.clearCut() }
                guard let j = self.tabs.firstIndex(where: { $0.id == destTab }),
                      self.tabs[j].location == destLoc else { return }
                self.refreshTab(id: destTab)
            }
        }
    }

    /// Books a landed job on the undo stack, failed and cancelled ones included
    /// for the part that went through, and reports what did not.
    @discardableResult
    func settle(_ job: TransferJob) -> Bool {
        if let step = UndoAction(job) { push(step) }
        if !job.failures.isEmpty { sheet = .transferFailed(job) }
        else if case .failed(let message) = job.state { sheet = .error(message) }
        return job.state == .finished
    }

    /// Runs again what a job could not do. Items already copied inside a
    /// half-done folder are left alone.
    func retry(_ job: TransferJob) {
        let groups = Dictionary(grouping: job.failures.filter { $0.destination != nil }) { $0.destination! }
        for (destination, failures) in groups {
            // Only whole sources of a move are moved: a file that failed inside
            // a folder is completed at the destination, its original kept.
            let top = Set(job.sources.map(\.path))
            for (whole, items) in Dictionary(grouping: failures, by: { top.contains($0.source.path) }) {
                runTransfer(kind: whole ? job.kind : .copy, sources: items.map(\.source), to: destination,
                            conflict: job.conflict, decisions: job.decisions, onSettled: nil)
            }
        }
    }

    func back() {
        guard tab.canGoBack else { NSSound.beep(); return }
        let left = tab.location
        tab.index -= 1; tab.selection = []; tab.searching = false; tab.search = ""
        reload()
        selectOrigin(left)
    }

    /// Coming out of a folder leaves it selected, so the keyboard carries on
    /// from there.
    private func selectOrigin(_ left: Location) {
        guard case .folder(let child) = left, case .folder(let here) = tab.location,
              child.deletingLastPathComponent().path == here.path else { return }
        reveal(child.path)
    }

    /// Selects an item and scrolls to it, now or as soon as a listing still
    /// running in the background delivers it.
    func reveal(_ path: String) {
        pendingReveal = (tab.id, path)
        settleReveal()
    }

    private var pendingReveal: (tab: UUID, path: String)?

    private func settleReveal() {
        guard let p = pendingReveal, p.tab == tab.id else { return }
        // By name as well: a listing can spell the folder differently (/var, /private/var).
        let name = (p.path as NSString).lastPathComponent
        guard let id = (tab.items.first { $0.id == p.path } ?? tab.items.first { $0.url.lastPathComponent == name })?.id
        else { return }
        pendingReveal = nil
        tab.selection = [id]; tab.anchor = id; tab.lead = id
        // Next turn: the list for the new folder has to exist to scroll.
        DispatchQueue.main.async { self.tab.scrollTarget = id }
    }

    func forward() {
        guard tab.canGoForward else { NSSound.beep(); return }
        tab.index += 1; tab.selection = []; tab.searching = false; tab.search = ""
        reload()
    }

    /// Jump to a point in the tab's history, like Explorer's ⌄ dropdown.
    func goHistory(_ i: Int) {
        guard tab.history.indices.contains(i), i != tab.index else { return }
        tab.index = i; tab.selection = []; tab.searching = false; tab.search = ""
        reload()
    }

    var isInsideArchive: Bool {
        if case .archive = tab.location { return true }
        return false
    }

    func up() {
        switch tab.location {
        case .sftp(let server, let path):
            guard path.count > 1 else { return }
            go(to: .sftp(server, (path as NSString).deletingLastPathComponent))
            reveal(SFTP.url(server, path).path)
        case .archive(let archive, let inner):
            if inner.isEmpty {
                go(to: archive.deletingLastPathComponent())
            } else {
                var parts = inner.split(separator: "/").map(String.init)
                parts.removeLast()
                go(to: .archive(archive, parts.joined(separator: "/")))
            }
        case .folder(let url):
            if url.path == "/" { go(to: .thisPC) }
            else { go(to: url.deletingLastPathComponent()); reveal(url.path) }
        case .networkHost: go(to: .network)
        case .gallery, .network, .recycleBin: go(to: .home)
        case .thisPC: go(to: .home)
        case .home: NSSound.beep()
        }
    }

    var canGoUp: Bool {
        if case .home = tab.location { return false }
        if let remote { return remote.path.count > 1 }
        return true
    }

    func open(_ item: FileItem) {
        onInteract?()
        if case .archive(let archive, let inner) = tab.location {
            let entry = inner.isEmpty ? item.name : inner + "/" + item.name
            if item.isDirectory {
                go(to: .archive(archive, entry))
            } else {
                // Extracting a single file still spawns bsdtar; keep it off
                // the main thread so the window never freezes mid-open.
                openMember(archive, entry: entry, name: item.name)
            }
            return
        }
        if SFTP.parse(item.url) != nil { openRemote(item); return }
        if item.isDirectory && !item.isPackage {
            go(to: item.url)
        } else if Archives.isArchive(item.url) {
            go(to: .archive(item.url, ""))
        } else {
            NSWorkspace.shared.open(item.url)
        }
    }

    // MARK: Archives

    /// Extracts the whole archive, or just the selection when browsing inside one.
    func extractSelection() {
        if case .archive(let archive, let inner) = tab.location {
            let selected = selectedItems
            let destination = Archives.extractionFolder(for: archive)
            let entries = selected.map { inner.isEmpty ? $0.name : inner + "/" + $0.name }
            runExtraction(archive, entries: entries, to: destination)
            return
        }
        guard let item = selectedItems.first(where: { Archives.isArchive($0.url) }) else {
            NSSound.beep()
            return
        }
        runExtraction(item.url, entries: [], to: Archives.extractionFolder(for: item.url))
    }

    func openSelection() {
        let sel = selectedItems
        if sel.count == 1 { open(sel[0]) }
        else { for i in sel where !(i.isDirectory && !i.isPackage) { NSWorkspace.shared.open(i.url) } }
    }

    // MARK: Tabs

    func openTab(_ loc: Location = .home) {
        var t = TabState()
        t.history = [loc]
        tabs.append(t)
        active = tabs.count - 1
        reload()
    }

    /// Tabs closed in this pane, newest last, for Ctrl+Shift+T.
    private var closedTabs: [TabState] = []

    func reopenClosedTab() {
        guard var t = closedTabs.popLast() else { NSSound.beep(); return }
        t.items = []; t.selection = []; t.anchor = nil; t.lead = nil
        t.search = ""; t.searching = false; t.editing = nil
        tabs.append(t)
        active = tabs.count - 1
        reload()
    }

    func closeTab(_ idx: Int) {
        guard tabs.count > 1 else {
            NSApp.keyWindow?.performClose(nil)
            return
        }
        closedTabs.append(tabs[idx])
        if closedTabs.count > 10 { closedTabs.removeFirst() }
        tabs.remove(at: idx)
        if idx < active { active -= 1 } else { active = min(active, tabs.count - 1) }
        reload()
    }

    /// Closes every tab but one, or only those to its right.
    func closeOtherTabs(than i: Int, rightOnly: Bool = false) {
        guard tabs.indices.contains(i) else { return }
        let keep = tabs[i].id
        for t in tabs.enumerated().reversed() where t.element.id != keep && (!rightOnly || t.offset > i) {
            closedTabs.append(t.element)
        }
        closedTabs = Array(closedTabs.suffix(10))
        tabs = tabs.enumerated().filter { $0.element.id == keep || (rightOnly && $0.offset < i) }.map(\.element)
        active = rightOnly ? min(active, tabs.count - 1) : 0
        reload()
    }

    func moveTab(from: Int, to: Int) {
        guard from != to, tabs.indices.contains(from), tabs.indices.contains(to) else { return }
        let current = tabs[active].id
        var next = tabs
        next.insert(next.remove(at: from), at: to)
        // Both change together: `active` must never point at another tab.
        tabs = next
        active = next.firstIndex { $0.id == current } ?? active
    }

    func nextTab() { active = (active + 1) % tabs.count; reload() }
    func prevTab() { active = (active - 1 + tabs.count) % tabs.count; reload() }
    func selectTab(_ i: Int) { guard i < tabs.count else { return }; active = i; reload() }

    // MARK: Selection

    var selectedItems: [FileItem] {
        let t = tab
        switch t.selection.count {
        case 0: return []
        case 1: return t.items.first { $0.id == t.selection.first }.map { [$0] } ?? []
        default: return t.items.filter { t.selection.contains($0.id) }
        }
    }

    func select(_ item: FileItem, extend: Bool, toggle: Bool) {
        onInteract?()
        var t = tab
        if toggle {
            if t.selection.contains(item.id) { t.selection.remove(item.id) }
            else { t.selection.insert(item.id) }
            t.anchor = item.id
        } else if extend, let anchor = t.anchor,
                  let a = t.items.firstIndex(where: { $0.id == anchor }),
                  let b = t.items.firstIndex(where: { $0.id == item.id }) {
            let range = a <= b ? a...b : b...a
            t.selection = Set(range.map { t.items[$0].id })
        } else {
            t.selection = [item.id]
            t.anchor = item.id
        }
        t.lead = item.id
        tab = t
    }

    /// Applies a rubber-band selection on top of whatever it started from.
    func applyMarquee(_ ids: Set<String>, base: Set<String>) {
        let combined = base.union(ids)
        if tab.selection != combined {
            onInteract?()
            tab.selection = combined
        }
    }

    func selectAll() { tab.selection = Set(tab.items.map(\.id)) }
    func selectNone() { tab.selection = [] }
    func invertSelection() {
        let all = Set(tab.items.map(\.id))
        tab.selection = all.subtracting(tab.selection)
    }

    /// The flat on-screen order: respects grouping and collapsed groups.
    /// Identical to `tab.items` when grouping is off.
    var visibleItems: [FileItem] {
        guard groupBy != "(None)" else { return tab.items }
        return displayGroups.flatMap { collapsedGroups.contains($0.title) ? [] : $0.items }
    }

    func moveSelection(by delta: Int, extend: Bool) {
        let shown = visibleItems
        guard !shown.isEmpty else { return }
        let current = tab.lead.flatMap { id in shown.firstIndex { $0.id == id } } ?? -1
        let next = max(0, min(shown.count - 1, current + delta))
        let item = shown[next]
        if extend { select(item, extend: true, toggle: false) }
        else { select(item, extend: false, toggle: false) }
        tab.scrollTarget = item.id
    }

    func selectFirst() {
        guard let f = visibleItems.first else { return }
        select(f, extend: false, toggle: false); tab.scrollTarget = f.id
    }

    func selectLast() {
        guard let l = visibleItems.last else { return }
        select(l, extend: false, toggle: false); tab.scrollTarget = l.id
    }

    /// Type-ahead: jump to the next item starting with the typed prefix.
    private(set) var typeAhead = ""
    private var typeAheadStamp = Date.distantPast

    /// Clears the type-ahead buffer (used when a view takes over the keyboard).
    func resetTypeAhead() {
        typeAhead = ""
        typeAheadStamp = .distantPast
    }
    func typeSelect(_ ch: String) {
        let now = Date()
        if now.timeIntervalSince(typeAheadStamp) > 1.0 { typeAhead = "" }
        typeAheadStamp = now
        typeAhead += ch.lowercased()
        if let hit = tab.items.first(where: { $0.displayName.lowercased().hasPrefix(typeAhead) }) {
            select(hit, extend: false, toggle: false)
            tab.scrollTarget = hit.id
        }
    }

    // MARK: Clipboard actions

    var currentDirectory: URL? {
        switch tab.location {
        case .folder(let u): return u
        case .archive: return nil
        case .gallery: return Places.pictures
        case .recycleBin: return Places.trash
        case .network: return URL(fileURLWithPath: "/Volumes")
        default: return nil
        }
    }

    /// Unmounts a volume; a busy one is reported the way Explorer does.
    func eject(_ url: URL) {
        DispatchQueue.global(qos: .userInitiated).async {
            do { try NSWorkspace.shared.unmountAndEjectDevice(at: url) }
            catch {
                DispatchQueue.main.async {
                    self.sheet = .error(tr("The device “%@” is currently in use. Close any programs that might be using it, and then try again.", Places.displayName(for: url)))
                }
                return
            }
            DispatchQueue.main.async { self.reload() }
        }
    }

    func copySelection() {
        let sel = selectedItems
        guard !sel.isEmpty else { return }
        Clipboard.copy(sel.map(\.url))
        flash(trp(sel.count, "%@ item copied", "%@ items copied"))
    }

    func cutSelection() {
        // Moving off a server would mean deleting there: copy, then delete.
        guard remote == nil else { NSSound.beep(); return }
        let sel = selectedItems
        guard !sel.isEmpty else { return }
        Clipboard.cut(sel.map(\.url))
        flash(trp(sel.count, "%@ item cut", "%@ items cut"))
    }

    func paste() {
        guard let dir = transferTarget else { NSSound.beep(); return }
        let urls = Clipboard.urls
        guard !urls.isEmpty else { NSSound.beep(); return }
        let cutting = Clipboard.isCut
        // The cut marker is only cleared once the move has actually landed.
        // Clearing it up front meant a failed move (locked volume, permissions)
        // left the user with an empty pasteboard and no way to retry.
        transfer(kind: cutting ? .move : .copy, sources: urls, to: dir) { landed in
            if cutting && landed { Clipboard.clearCut() }
        }
    }

    /// Hands a copy or move to the background queue and folds the result into
    /// the undo stack once it lands.
    func transfer(kind: TransferJob.Kind, sources: [URL], to destination: URL,
                  onSettled: ((Bool) -> Void)? = nil) {
        // To or from a server it is always a copy: a move would have to delete
        // the originals on the strength of what the other side reported.
        if let target = SFTP.parse(destination) { upload(sources, to: target); return }
        let remote = sources.filter { SFTP.parse($0) != nil }
        if !remote.isEmpty { download(remote, to: destination); return }
        resolveConflicts(kind: kind, sources: sources, in: destination) { [weak self] policy, decisions in
            self?.runTransfer(kind: kind, sources: sources, to: destination,
                              conflict: policy, decisions: decisions, onSettled: onSettled)
        }
    }

    /// Windows asks "Replace or Skip Files" when the destination already holds
    /// items with the same names. No clash, no question.
    func resolveConflicts(kind: TransferJob.Kind, sources: [URL], in destination: URL,
                          then run: @escaping (TransferJob.Conflict, [String: TransferJob.Conflict]) -> Void) {
        let ask: ([URL]) -> Void = { [weak self] clashes in
            guard !clashes.isEmpty else { run(.rename, [:]); return }
            self?.sheet = .conflicts(ConflictPrompt(kind: kind, total: sources.count, clashes: clashes,
                                                    destination: destination, resolve: run))
        }
        guard Loader.isRemote(destination) else { ask(Transfers.conflicts(sources, in: destination)); return }
        DispatchQueue.global(qos: .userInitiated).async {
            let clashes = Transfers.conflicts(sources, in: destination)
            DispatchQueue.main.async { ask(clashes) }
        }
    }

    private func runTransfer(kind: TransferJob.Kind, sources: [URL], to destination: URL,
                             conflict: TransferJob.Conflict, decisions: [String: TransferJob.Conflict],
                             onSettled: ((Bool) -> Void)?) {
        TransferQueue.shared.enqueue(kind: kind, sources: sources, to: destination, conflict: conflict,
                                     decisions: decisions) { [weak self] job in
            guard let self else { return }
            let succeeded = self.settle(job)
            self.reload()
            let landed = Set((job.created + job.moved.map(\.to)).map { $0.lastPathComponent })
            if !landed.isEmpty {
                self.tab.selection = Set(self.tab.items.filter { landed.contains($0.name) }.map(\.id))
            }
            onSettled?(succeeded)
        }
    }

    func pasteShortcut() {
        guard let dir = currentDirectory else { return }
        Ops.makeShortcut(for: Clipboard.urls, in: dir)
        reload()
    }

    func copyPath() {
        let sel = selectedItems
        if remote != nil {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(sel.isEmpty ? addressPath : sel.compactMap { SFTP.parse($0.url)?.path }.joined(separator: "\n"), forType: .string)
            flash(tr("Path copied"))
            return
        }
        let paths = sel.isEmpty ? [currentDirectory?.path].compactMap { $0 } : sel.map { "\"\($0.url.path)\"" }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(paths.joined(separator: " "), forType: .string)
        flash(tr("Path copied"))
    }

    // MARK: Mutations

    func deleteSelection(permanent: Bool) {
        let sel = selectedItems
        guard !sel.isEmpty else { NSSound.beep(); return }
        if permanent || remote != nil {   // a server has no Recycle Bin
            sheet = .confirmDelete(sel, permanent: true)
        } else {
            performDelete(sel, permanent: false)
        }
    }

    func performDelete(_ items: [FileItem], permanent: Bool) {
        tab.selection = []
        if remote != nil { onServer { try SFTP.delete($0, items) }; return }
        let urls = items.map(\.url)
        // Trash/remove calls on a sleeping SMB/NAS mount block in-kernel until
        // the client times out: run the destructive part off the main thread
        // when anything remote is involved. Local deletes stay synchronous so
        // the undo stack and the listing settle within the same run-loop turn.
        // So does erasing a folder for good, which visits every file in it.
        let remote = urls.contains(where: { Loader.isRemote($0) })
        if remote || (permanent && items.contains(where: \.isDirectory)) {
            // Cover the wait with the same "waiting for server" card the
            // listings use: the delete itself, not just the relist, can stall.
            let tabID = tab.id
            if remote { waitingTab = tabID } else { flash(tr("Deleting")) }
            DispatchQueue.global(qos: .userInitiated).async {
                let outcome: DeleteOutcome
                if permanent {
                    outcome = .permanent(Ops.deleteForever(urls))
                } else {
                    outcome = .trashed(Ops.trash(urls))
                }
                DispatchQueue.main.async {
                    if self.waitingTab == tabID { self.waitingTab = nil }
                    self.finishDelete(outcome, items: items, permanent: permanent)
                }
            }
            return
        }
        let outcome: DeleteOutcome
        if permanent {
            outcome = .permanent(Ops.deleteForever(urls))
        } else {
            outcome = .trashed(Ops.trash(urls))
        }
        finishDelete(outcome, items: items, permanent: permanent)
    }

    enum DeleteOutcome { case permanent(Error?), trashed([(original: URL, trashed: URL)]) }

    private func finishDelete(_ outcome: DeleteOutcome, items: [FileItem], permanent: Bool) {
        switch outcome {
        case .permanent(let error):
            if let error { sheet = .error(tr("Could not delete: %@", error.localizedDescription)) }
        case .trashed(let trashed):
            if !trashed.isEmpty { push(.trash(items: trashed)) }
            // Volumes without a Trash (SMB/NAS) can't recycle: like Windows,
            // offer to delete permanently instead of failing silently.
            let done = Set(trashed.map(\.original.path))
            let failed = items.filter { !done.contains($0.url.path) }
            if !failed.isEmpty { sheet = .confirmDelete(failed, permanent: true) }
        }
        tab.selection = []
        reload()
    }

    func beginRename() {
        guard let first = selectedItems.first else { NSSound.beep(); return }
        tab.editing = first.id
    }

    /// Renames one specific item. This is what a second click on an
    /// already-selected name does in Explorer and in the Finder: the click
    /// that lands on an item that is already the sole selection turns its
    /// label into an editable field instead of just re-selecting it.
    func beginRename(_ item: FileItem) {
        // The item must still be in this listing: a click can arrive after the
        // pane has navigated (double-click that opens a folder).
        guard tab.editing == nil, tab.items.contains(where: { $0.id == item.id })
        else { return }
        onInteract?()
        var t = tab
        if t.selection != [item.id] {
            t.selection = [item.id]
            t.anchor = item.id
        }
        t.lead = item.id
        t.editing = item.id
        tab = t
    }

    /// When an inline rename last resolved, in wall-clock time. The outside
    /// click that commits it (the blur guard in `WinField`) lands on this
    /// listing a beat later; it must not read as a fresh second click on the
    /// sole selection and reopen the very rename it just closed.
    private(set) var lastRenameCommit = Date.distantPast
    var freshRenameCommit: Bool {
        Date().timeIntervalSince(lastRenameCommit) < 0.4
    }

    /// Renames, creates and the like on a network volume block the calling
    /// thread until the server answers; run them off the main thread there
    /// and deliver `then` back on main. Local volumes take the synchronous
    /// path so the listing settles in the same run-loop turn (and the
    /// self-test sees the effect immediately).
    private static func message(for error: Error, invalid: String?) -> String {
        if (error as? CocoaError)?.code == .fileWriteFileExists {
            return tr("A file with that name already exists in this folder.")
        }
        return invalid ?? error.localizedDescription
    }

    private func mutate(url: URL, _ op: @escaping () throws -> URL,
                        invalidMessage: String? = nil, then: @escaping (URL) -> Void) {
        guard Loader.isRemote(url) else {
            do { then(try op()) }
            catch { sheet = .error(Self.message(for: error, invalid: invalidMessage)) }
            return
        }
        let tabID = tab.id
        waitingTab = tabID
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result(catching: { try op() })
            DispatchQueue.main.async {
                guard let self else { return }
                if self.waitingTab == tabID { self.waitingTab = nil }
                switch result {
                case .success(let dest): then(dest)
                case .failure(let error):
                    self.sheet = .error(Self.message(for: error, invalid: invalidMessage))
                }
            }
        }
    }

    func commitRename(_ item: FileItem, to newName: String) {
        tab.editing = nil
        lastRenameCommit = Date()
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != item.name else { return }
        var final = trimmed
        // Windows keeps the extension when it is hidden in the UI.
        if !prefs.showExtensions && !item.ext.isEmpty && (trimmed as NSString).pathExtension.isEmpty {
            final = "\(trimmed).\(item.ext)"
        }
        if let at = SFTP.parse(item.url) {
            guard Ops.isValidName(final) else { sheet = .error(tr("The file name you specified is not valid or too long.")); return }
            // -l: the default one silently replaces a file that has that name.
            let to = SFTP.join((at.path as NSString).deletingLastPathComponent, final)
            onServer({ try SFTP.run($0, ["rename -l \(SFTP.quote(at.path)) \(SFTP.quote(to))"]) }) { self.reveal(SFTP.url(at.server, to).path) }
            return
        }
        mutate(url: item.url, { try Ops.rename(item.url, to: final) },
               invalidMessage: tr("The file name you specified is not valid or too long.")) { dest in
            self.push(.rename(from: item.url, to: dest))
            if let i = self.tab.found.firstIndex(where: { $0.id == item.id }), let renamed = Loader.folderNow(at: dest) { self.tab.found[i] = renamed }
            self.refreshTab(id: self.tab.id)
            self.tab.selection = [dest.path]
        }
    }

    func newFolder() {
        if let remote {
            let name = SFTP.freeName(tr("New folder"), taken: []).replacingOccurrences(of: " (2)", with: "")
            let free = tab.items.contains { $0.name == name } ? SFTP.freeName(name, taken: Set(tab.items.map(\.name))) : name
            let path = SFTP.join(remote.path, free)
            onServer({ try SFTP.run($0, ["mkdir " + SFTP.quote(path)]) }) { self.reveal(SFTP.url(remote.server, path).path) }
            return
        }
        guard let dir = currentDirectory else { NSSound.beep(); return }
        mutate(url: dir, { try Ops.newFolder(in: dir) }) { url in
            self.push(.create(url: url))
            self.reload()
            self.tab.selection = [url.path]
            self.tab.editing = url.path
            self.tab.scrollTarget = url.path
        }
    }

    func newFile(from template: URL) {
        guard let dir = currentDirectory else { NSSound.beep(); return }
        mutate(url: dir, {
            let dest = Ops.uniqueURL(for: template.lastPathComponent, in: dir, copySuffix: false)
            try Ops.fm.copyItem(at: template, to: dest)
            return dest
        }) { url in
            self.push(.create(url: url))
            self.reload()
            self.tab.selection = [url.path]
            self.tab.editing = url.path
        }
    }

    func newFile(named name: String, contents: Data = Data()) {
        guard let dir = currentDirectory else { NSSound.beep(); return }
        mutate(url: dir, { try Ops.newFile(in: dir, name: name, contents: contents) }) { url in
            self.push(.create(url: url))
            self.reload()
            self.tab.selection = [url.path]
            self.tab.editing = url.path
        }
    }

    /// Batch renames land on the undo stack as a single step.
    func recordBatchRename(_ renames: [(from: URL, to: URL)]) {
        guard !renames.isEmpty else { return }
        push(.move(items: renames))
        flash(trp(renames.count, "Renamed %@ item", "Renamed %@ items"))
    }

    /// A plain zip next to the files, no questions asked.
    func zipSelection() {
        guard let dir = currentDirectory else { return }
        let urls = selectedItems.map(\.url)
        guard !urls.isEmpty else { return }
        compress(urls, to: Ops.uniqueURL(for: Archives.suggestedName(urls) + ".zip", in: dir, copySuffix: false),
                 format: .zip, level: .normal, password: "")
    }

    func showProperties() {
        guard remote == nil else { NSSound.beep(); return }
        let sel = selectedItems
        if sel.isEmpty, let dir = currentDirectory, let item = Loader.folderNow(at: dir) {
            sheet = .properties([item])
        } else if !sel.isEmpty {
            sheet = .properties(sel)
        }
    }

    // MARK: Undo / redo

    private func push(_ a: UndoAction) {
        undoStack.append(a)
        redoStack.removeAll()
        if undoStack.count > 50 { undoStack.removeFirst() }
    }

    func undo() {
        guard let a = undoStack.popLast() else { NSSound.beep(); return }
        invert(a) { inverse, failures in
            if let inverse { self.redoStack.append(inverse) }
            if failures > 0 {
                self.sheet = .error(trp(failures, "%@ item could not be reverted — the original path is occupied or gone.", "%@ items could not be reverted — the original path is occupied or gone."))
            }
            self.flash(tr("Undo %@", a.label))
        }
    }

    func redo() {
        guard let a = redoStack.popLast() else { NSSound.beep(); return }
        invert(a) { inverse, failures in
            if let inverse { self.undoStack.append(inverse) }
            if failures > 0 {
                self.sheet = .error(trp(failures, "%@ item was not reapplied — something occupies the target now.", "%@ items were not reapplied — something occupies the target now."))
            }
        }
    }

    /// Off the main thread when a share is involved: it may be asleep.
    private func invert(_ a: UndoAction, then done: @escaping (UndoAction?, Int) -> Void) {
        let finish: ((inverse: UndoAction?, failures: Int)) -> Void = { r in
            done(r.inverse, r.failures)
            self.reloadTabsTouchedBy(a)
        }
        guard a.urls.contains(where: { Loader.isRemote($0.deletingLastPathComponent()) }) else { finish(a.invert()); return }
        let tabID = tab.id
        waitingTab = tabID
        DispatchQueue.global(qos: .userInitiated).async {
            let r = a.invert()
            DispatchQueue.main.async {
                if self.waitingTab == tabID { self.waitingTab = nil }
                finish(r)
            }
        }
    }

    /// Undo and redo change folders the active tab may not even be showing;
    /// refresh every tab of this pane that has one of the touched folders open.
    private func reloadTabsTouchedBy(_ a: UndoAction) {
        let dirs = Set(a.urls.map { $0.deletingLastPathComponent().standardizedFileURL.path })
        let activeID = tab.id
        for i in tabs.indices {
            guard tabs[i].id != activeID, let u = tabs[i].location.url,
                  dirs.contains(u.standardizedFileURL.path) else { continue }
            refreshTab(id: tabs[i].id)  // remote folders listed off the main thread
        }
        reload()
    }

    // MARK: Status

    func flash(_ message: String) {
        statusMessage = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
            if self?.statusMessage == message { self?.statusMessage = nil }
        }
    }

    var statusText: String {
        if let m = statusMessage { return m }
        if searchRunning { return tr("Searching…") + " " + trp(tab.items.count, "%@ item", "%@ items") }
        var n = tab.items.count
        if case .home = tab.location, !tab.searching { n = Places.quickAccess.count + recentFiles.count }
        let count = trp(n, "%@ item", "%@ items")
        return isFlat ? count + " · " + tr("Flat view") : count
    }

    var selectionText: String? {
        let sel = selectedItems
        guard !sel.isEmpty else { return nil }
        let bytes = sel.reduce(Int64(0)) { $0 + $1.size }
        let sizePart = sel.contains(where: { $0.isDirectory }) ? "" : "  \(FileItem.friendlySize(bytes))"
        return trp(sel.count, "%@ item selected", "%@ items selected") + sizePart
    }

    // MARK: Breadcrumbs

    struct Crumb: Identifiable {
        let id = UUID()
        let title: String
        let location: Location
        let icon: Icon?
    }

    var breadcrumbs: [Crumb] {
        switch tab.location {
        case .home: return [Crumb(title: tr("Home"), location: .home, icon: .home)]
        case .thisPC: return [Crumb(title: tr("This PC"), location: .thisPC, icon: .thisPC)]
        case .gallery: return [Crumb(title: tr("Gallery"), location: .gallery, icon: .gallery)]
        case .network: return [Crumb(title: tr("Network"), location: .network, icon: .network)]
        case .networkHost:
            return [Crumb(title: tr("Network"), location: .network, icon: .network),
                    Crumb(title: tab.location.title, location: tab.location, icon: .network)]
        case .recycleBin: return [Crumb(title: tr("Recycle Bin"), location: .recycleBin, icon: .recycleBin)]
        case .sftp(let server, let path):
            var crumbs = [Crumb(title: server, location: .sftp(server, "/"), icon: .network)]
            var sofar = ""
            for part in path.split(separator: "/") {
                sofar += "/" + part
                crumbs.append(Crumb(title: String(part), location: .sftp(server, sofar), icon: nil))
            }
            return crumbs
        case .archive(let archive, let inner):
            var crumbs = folderCrumbs(archive.deletingLastPathComponent())
            crumbs.append(Crumb(title: archive.lastPathComponent,
                                location: .archive(archive, ""), icon: .compress))
            var accumulated = ""
            for part in inner.split(separator: "/") {
                accumulated = accumulated.isEmpty ? String(part) : accumulated + "/" + part
                crumbs.append(Crumb(title: String(part),
                                    location: .archive(archive, accumulated), icon: nil))
            }
            return crumbs
        case .folder(let url):
            return folderCrumbs(url)
        }
    }

    private func folderCrumbs(_ url: URL) -> [Crumb] {
        var crumbs: [Crumb] = []
        var u = url
        while true {
            crumbs.insert(Crumb(title: Places.displayName(for: u), location: .folder(u),
                                icon: crumbs.isEmpty ? Places.icon(for: u) : nil), at: 0)
            if u.path == "/" || u.path == Places.home.path { break }
            let parent = u.deletingLastPathComponent()
            if parent.path == u.path { break }
            u = parent
        }
        crumbs.insert(Crumb(title: tr("This PC"), location: .thisPC, icon: .thisPC), at: 0)
        return crumbs
    }

    var addressPath: String {
        currentDirectory?.path ?? remote.map { SFTP.address($0.server, $0.path) } ?? tab.location.title
    }

    func navigateToTypedPath(_ raw: String) {
        var text = raw.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        if let server = SFTP.location(from: text) { RemoteServers.remember(text); go(to: server); return }
        if text.hasPrefix("~") {
            text = Places.home.path + String(text.dropFirst())
        }
        let path = (text as NSString).expandingTildeInPath
        let tabID = tab.id, gen = loadGen, remote = Mounts.isRemote(path)
        if remote { waitingTab = tabID }
        Mounts.ask(about: [path]) { () -> (url: URL, isDir: Bool)? in
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else { return nil }
            return (URL(fileURLWithPath: path), isDir.boolValue)
        } then: { found in
            if remote {
                guard gen == self.loadGen, self.tab.id == tabID else { return }   // gone elsewhere meanwhile
                self.waitingTab = nil
            }
            guard let found else {
                self.sheet = .error(tr("Windows can't find '%@'. Check the spelling and try again.", raw)); return
            }
            if found.isDir { self.go(to: found.url) } else { NSWorkspace.shared.open(found.url) }
        }
    }
}

// MARK: - Live folder watching

final class DirectoryWatcher {
    private var source: DispatchSourceFileSystemObject?
    private var fd: Int32 = -1

    init?(url: URL, onChange: @escaping () -> Void) {
        fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        let s = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        var pending = false
        s.setEventHandler {
            guard !pending else { return }
            pending = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                pending = false
                onChange()
            }
        }
        s.setCancelHandler { [fd] in close(fd) }
        s.resume()
        source = s
    }

    deinit { source?.cancel() }
}
