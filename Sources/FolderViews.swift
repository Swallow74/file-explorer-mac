import Foundation

/// How a folder is shown: view mode, sort order and grouping.
struct ViewLayout: Codable, Equatable {
    var mode: ViewMode
    var sort: SortKey
    var ascending: Bool
    var group: String

    /// What a folder nobody has customised uses.
    static var standard: ViewLayout {
        let p = Prefs.shared
        return ViewLayout(mode: p.viewMode, sort: p.sortKey, ascending: p.sortAscending, group: p.groupBy)
    }
}

/// Remembers the view each folder was left in, as Explorer and the Finder do.
/// With `Prefs.rememberViews` off there is one view for everything.
enum FolderViews {
    private static let limit = 1000
    /// Most recently changed last.
    private static var saved: [Entry] = load()
    private struct Entry: Codable { let key: String; let layout: ViewLayout }

    static let changed = Notification.Name("winexp.folderViews")

    private static func load() -> [Entry] {
        Store.defaults.data(forKey: "folderViews").flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }

    private static func key(_ location: Location) -> String {
        switch location {
        case .folder(let url): return url.standardizedFileURL.path
        case .archive: return "Archive"
        default: return location.stableName
        }
    }

    static func layout(for location: Location) -> ViewLayout {
        guard Prefs.shared.rememberViews else { return .standard }
        let k = key(location)
        return saved.last { $0.key == k }?.layout ?? .standard
    }

    static func remember(_ layout: ViewLayout, for location: Location) {
        guard Prefs.shared.rememberViews else { applyToAll(layout); return }
        let k = key(location)
        saved.removeAll { $0.key == k }
        if layout != .standard { saved.append(Entry(key: k, layout: layout)) }
        if saved.count > limit { saved.removeFirst(saved.count - limit) }
        Store.defaults.set(try? JSONEncoder().encode(saved), forKey: "folderViews")
    }

    /// Makes this the view of every folder, forgetting the individual ones.
    static func applyToAll(_ layout: ViewLayout) {
        let p = Prefs.shared
        p.viewMode = layout.mode; p.sortKey = layout.sort
        p.sortAscending = layout.ascending; p.groupBy = layout.group
        saved = []
        Store.defaults.removeObject(forKey: "folderViews")
        NotificationCenter.default.post(name: changed, object: nil)
    }
}

extension Explorer {
    var viewMode: ViewMode { get { layout.mode } set { change { $0.mode = newValue } } }
    var sortKey: SortKey { get { layout.sort } set { change { $0.sort = newValue } } }
    var sortAscending: Bool { get { layout.ascending } set { change { $0.ascending = newValue } } }
    var groupBy: String { get { layout.group } set { change { $0.group = newValue } } }

    private func change(_ edit: (inout ViewLayout) -> Void) {
        var next = layout
        edit(&next)
        guard next != layout else { return }
        setLayout(next)
        FolderViews.remember(next, for: tab.location)
    }
}
