import SwiftUI
import AppKit

/// Listings for the columns beside the active one. Always read off the main
/// thread; a stale answer is shown while a fresh one is on its way.
final class ColumnCache: ObservableObject {
    static let shared = ColumnCache()
    @Published private var listings: [String: (at: Date, items: [FileItem])] = [:]
    private var inFlight: Set<String> = []

    func items(in url: URL, showHidden: Bool) -> [FileItem] {
        let key = "\(showHidden):\(url.path)"
        let hit = listings[key]
        if hit.map({ Date().timeIntervalSince($0.at) > 5 }) ?? true, !inFlight.contains(key) {
            inFlight.insert(key)
            DispatchQueue.global(qos: .userInitiated).async {
                let items = Loader.contents(of: url, showHidden: showHidden)
                DispatchQueue.main.async {
                    self.inFlight.remove(key)
                    if self.listings.count > 60 { self.listings = [:] }
                    self.listings[key] = (Date(), items)
                }
            }
        }
        return hit?.items ?? []
    }
}

/// The Finder's column view: the folders above on the left, the current folder
/// in the middle with everything a list offers, and what is selected — a
/// folder's contents or a file's preview — on the right.
struct ColumnsView: View {
    @ObservedObject var ex: Explorer
    let menus: MenuController
    @ObservedObject private var cache = ColumnCache.shared
    @ObservedObject private var prefs = Prefs.shared
    private let width: CGFloat = 240

    /// From the home folder (or the volume) down to the parent of this folder.
    static func ancestors(of url: URL) -> [URL] {
        var chain: [URL] = []
        var u = url
        while u.path != "/", u.path != Places.home.path, u.deletingLastPathComponent().path != "/Volumes" {
            u = u.deletingLastPathComponent()
            chain.insert(u, at: 0)
        }
        return chain
    }

    private var here: URL? {
        if case .folder(let u) = ex.tab.location, !ex.tab.searching, !ex.isFlat { return u }
        return nil
    }

    private func sorted(_ url: URL) -> [FileItem] {
        Loader.sort(cache.items(in: url, showHidden: prefs.showHidden), by: ex.sortKey, ascending: ex.sortAscending)
    }

    var body: some View {
        let chain = here.map(Self.ancestors) ?? []
        let path = chain.dropFirst() + [here].compactMap { $0 }
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(Array(zip(chain, path)), id: \.0) { folder, next in
                        side(folder, open: next)
                    }
                    active
                    if ex.selectedItems.count == 1, let item = ex.selectedItems.first, !ex.isInsideArchive {
                        if item.isDirectory && !item.isPackage { side(item.url, open: nil) }
                        else { PreviewCard(item: item).frame(width: 300) }
                    }
                    Color.clear.frame(width: 1).id("end")
                }
            }
            .onAppear { proxy.scrollTo("end", anchor: .trailing) }
            .onChange(of: ex.tab.location) { _, _ in proxy.scrollTo("end", anchor: .trailing) }
            .onChange(of: ex.tab.selection) { _, _ in proxy.scrollTo("end", anchor: .trailing) }
        }
    }

    private var active: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(ex.tab.items) { item in
                        ColumnRow(item: item, selected: ex.flags(item).selected, dimmed: ex.flags(item).cutOut,
                                  editing: ex.flags(item).editing ? ex : nil)
                            .itemInteraction(ex, menus, item)
                            .id(item.id)
                    }
                }
                .padding(4)
            }
            .id(ex.scrollKey)
            .marqueeZone(ex)
            .onChange(of: ex.tab.scrollTarget) { _, t in if let t { proxy.scrollTo(t, anchor: .center) } }
        }
        .frame(width: width)
        .overlay(alignment: .trailing) { Rectangle().fill(Win.divider).frame(width: 1) }
    }

    /// A column beside the active one. A click brings its folder in front,
    /// with the clicked item selected.
    private func side(_ folder: URL, open: URL?) -> some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(sorted(folder)) { item in
                    ColumnRow(item: item, selected: item.url.lastPathComponent == open?.lastPathComponent, dimmed: false, editing: nil)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if item.isDirectory && !item.isPackage { ex.go(to: item.url) }
                            else { ex.go(to: folder); ex.reveal(item.url.path) }
                        }
                        .onDrag { DragSelection.begin(item.url, selection: [item.url]) }
                        .onRightClick { p in
                            ex.go(to: folder); ex.reveal(item.url.path)
                            guard !ex.selectedItems.isEmpty else { return }
                            menus.show(id: "item", anchor: .zero, entries: ContextMenus.item(ex), width: 260,
                                       iconRow: ContextMenus.iconRow(ex), point: p)
                        }
                }
            }
            .padding(4)
        }
        .frame(width: width)
        .overlay(alignment: .trailing) { Rectangle().fill(Win.divider).frame(width: 1) }
    }
}

struct ColumnRow: View {
    let item: FileItem
    let selected: Bool
    let dimmed: Bool
    /// The pane, while this row's name is being edited.
    let editing: Explorer?
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            ItemIcon(item: item, size: 16)
            if let editing {
                RenameField(ex: editing, item: item).frame(height: 20)
            } else {
                Text(item.displayName)
                    .font(Win.body(12)).foregroundStyle(item.isHidden ? Win.textTertiary : Win.text)
                    .lineLimit(1).truncationMode(.middle)
                TagDots(tags: item.tags)
            }
            Spacer(minLength: 0)
            if item.isDirectory && !item.isPackage {
                Glyph(icon: .chevronRight, size: 10, color: Win.textTertiary, weight: 1.3)
            }
        }
        .opacity(dimmed ? 0.45 : 1)
        .padding(.horizontal, 6)
        .frame(height: 26)
        .background(WinRR(radius: 4).fill(selected ? Win.selected : (hovering ? Win.subtleHover : .clear)))
        .onHover { hovering = $0 }
    }
}
