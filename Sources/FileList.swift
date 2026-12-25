import SwiftUI
import AppKit

// MARK: - Right-click support (Windows-style flyouts instead of AppKit menus)

/// Routes right-clicks to the right target.
///
/// Rather than fighting AppKit hit-testing (which would also swallow the left
/// clicks SwiftUI needs), every context-menu target registers an invisible
/// marker view. A window-level monitor then picks the smallest registered
/// target under the pointer, falling back to the file-area background.
final class RightClickRouter {
    static let shared = RightClickRouter()

    private let targets = NSHashTable<RightClickCatcher.View>.weakObjects()
    /// Frame of each pane's file area, in root (window, top-left) coordinates.
    private var contentFrames: [ObjectIdentifier: CGRect] = [:]

    func setContentFrame(_ frame: CGRect, for owner: AnyObject) {
        contentFrames[ObjectIdentifier(owner)] = frame
    }

    func contentFrame(for owner: AnyObject) -> CGRect {
        contentFrames[ObjectIdentifier(owner)] ?? .zero
    }

    private var anyContentFrame: (CGPoint) -> Bool {
        { point in self.contentFrames.values.contains { $0.contains(point) } }
    }

    func register(_ view: RightClickCatcher.View) { targets.add(view) }
    func unregister(_ view: RightClickCatcher.View) { targets.remove(view) }

    /// Converts a window-coordinate event location into root coordinates.
    static func rootPoint(_ event: NSEvent) -> CGPoint {
        guard let content = event.window?.contentView else { return event.locationInWindow }
        let p = event.locationInWindow
        return CGPoint(x: p.x, y: content.bounds.height - p.y)
    }

    /// The most specific target under a point, if any.
    func target(at point: CGPoint, in window: NSWindow?) -> RightClickCatcher.View? {
        var best: RightClickCatcher.View?
        var bestArea = CGFloat.greatestFiniteMagnitude
        for view in targets.allObjects {
            guard view.window === window, !view.isHiddenOrHasHiddenAncestor,
                  let frame = view.rootFrame, frame.contains(point) else { continue }
            let area = frame.width * frame.height
            if area < bestArea { bestArea = area; best = view }
        }
        return best
    }

    /// Handles a right-click. Returns true when it was consumed.
    @discardableResult
    func route(_ event: NSEvent) -> Bool {
        let point = RightClickRouter.rootPoint(event)
        if let view = target(at: point, in: event.window) {
            view.onClick?(point)
            return true
        }
        if anyContentFrame(point) {
            NotificationCenter.default.post(name: .backgroundContextMenu, object: point)
            return true
        }
        return false
    }
}

struct RightClickCatcher: NSViewRepresentable {
    let onClick: (CGPoint) -> Void
    /// The wheel button, when it means something here.
    var onMiddle: (() -> Void)? = nil

    final class View: NSView {
        var onClick: ((CGPoint) -> Void)?
        var onMiddle: (() -> Void)?
        override var isFlipped: Bool { true }

        /// Invisible to hit-testing: the router dispatches to it explicitly.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { RightClickRouter.shared.unregister(self) }
            else { RightClickRouter.shared.register(self) }
        }

        /// This view's bounds in root (window, top-left origin) coordinates.
        var rootFrame: CGRect? {
            guard let window, let content = window.contentView else { return nil }
            let inWindow = convert(bounds, to: nil)
            return CGRect(x: inWindow.minX,
                          y: content.bounds.height - inWindow.maxY,
                          width: inWindow.width, height: inWindow.height)
        }
    }

    func makeNSView(context: Context) -> View {
        let v = View(); updateNSView(v, context: context); return v
    }
    func updateNSView(_ nsView: View, context: Context) { nsView.onClick = onClick; nsView.onMiddle = onMiddle }
}

extension View {
    /// Marks this view as a context-menu target. The marker sits behind the
    /// content and is invisible to SwiftUI hit-testing, so taps, drags and
    /// drops keep working exactly as before.
    func onRightClick(middle: (() -> Void)? = nil, perform: @escaping (CGPoint) -> Void) -> some View {
        background(RightClickCatcher(onClick: perform, onMiddle: middle).allowsHitTesting(false))
    }
}

// MARK: - Content area

struct FileArea: View {
    @ObservedObject var ex: Explorer
    @ObservedObject var menus: MenuController
    @ObservedObject var prefs = Prefs.shared
    @State private var dropTargeted = false

    var body: some View {
        ZStack {
            Win.content
            if case .home = ex.tab.location, !ex.tab.searching {
                HomeView(ex: ex, menus: menus)
            } else if ex.tab.location.isNetworkPage, !ex.tab.searching {
                NetworkView(ex: ex, menus: menus)
            } else if case .thisPC = ex.tab.location, !ex.tab.searching, !ex.tab.items.isEmpty {
                ThisPCView(ex: ex, menus: menus)
            } else if ex.tab.items.isEmpty && !ex.waitingOnCurrentTab {
                EmptyFolderView(ex: ex, menus: menus)
            } else {
                switch ex.viewMode {
                case .details:
                    DetailsView(ex: ex, menus: menus)
                case .columns:
                    ColumnsView(ex: ex, menus: menus)
                case .list:
                    ListFlowView(ex: ex, menus: menus)
                case .tiles, .content:
                    TilesView(ex: ex, menus: menus, mode: ex.viewMode)
                default:
                    IconGridView(ex: ex, menus: menus)
                }
            }
        }
        .background(GeometryReader { g in
            Color.clear
                .onAppear { RightClickRouter.shared.setContentFrame(g.frame(in: .named("root")), for: ex) }
                .onChange(of: g.frame(in: .named("root"))) { _, f in
                    RightClickRouter.shared.setContentFrame(f, for: ex)
                }
        })
        .onPreferenceChange(ItemFrameKey.self) { frames in
            MarqueeController.shared.setItems(frames, for: ex)
        }
        .overlay(
            Rectangle()
                .strokeBorder(Win.accent.opacity(dropTargeted ? 0.85 : 0), lineWidth: 2)
                .animation(.easeOut(duration: 0.15), value: dropTargeted)
                .allowsHitTesting(false)
        )
        .overlay {
            // A sleeping network share can take minutes to list; say so
            // loudly instead of letting the window look hung.
            if ex.waitingOnCurrentTab {
                WaitOverlay()
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            guard let dir = ex.transferTarget else { return false }
            dropTargeted = false
            return DropHandler.handle(providers: providers, into: dir, ex: ex, modifiers: NSEvent.modifierFlags)
        }
        .onReceive(NotificationCenter.default.publisher(for: .backgroundContextMenu)) { note in
            guard let point = note.object as? CGPoint else { return }
            // Only the pane the click landed in answers.
            guard RightClickRouter.shared.contentFrame(for: ex).contains(point) else { return }
            ex.onInteract?()
            ex.selectNone()
            menus.show(id: "bg", anchor: .zero, entries: ContextMenus.background(ex),
                       width: 250, iconRow: nil, point: point)
        }
    }
}

extension Notification.Name {
    static let backgroundContextMenu = Notification.Name("winexp.bgContextMenu")
}

/// The classic hourglass, told the Windows way: a card floating over the
/// content while a network volume's listing runs off the main thread, plus
/// a real hourglass cursor. The machine is working, not hung.
struct WaitOverlay: View {
    @State private var flipped = false

    /// AppKit dropped the wait cursor; draw the hourglass from the SF Symbol.
    static let hourglassCursor: NSCursor = {
        let size = NSSize(width: 24, height: 24)
        let config = NSImage.SymbolConfiguration(pointSize: 20, weight: .regular)
        let symbol = NSImage(systemSymbolName: "hourglass", accessibilityDescription: nil)?
            .withSymbolConfiguration(config) ?? NSImage()
        let image = NSImage(size: size)
        image.lockFocus()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.6)
        shadow.shadowBlurRadius = 2
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.set()
        symbol.draw(in: NSRect(origin: .zero, size: size))
        image.unlockFocus()
        return NSCursor(image: image, hotSpot: NSPoint(x: 12, y: 12))
    }()

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "hourglass")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(Win.accent)
                .rotationEffect(.degrees(flipped ? 180 : 0))
                .animation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true), value: flipped)
            Text(tr("Waiting for the network drive…"))
                .font(Win.body(12))
                .foregroundStyle(Win.textSecondary)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .background(WinRR(radius: 8).fill(Win.flyout))
        .overlay(WinRR(radius: 8).stroke(Win.cardStroke, lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 14, y: 5)
        .onAppear {
            flipped = true
            WaitOverlay.hourglassCursor.push()
        }
        .onDisappear { NSCursor.pop() }
        .allowsHitTesting(false)
    }
}

/// Windows' section band: chevron, bucket name, item count. Click folds
/// the group; the header stays, which is also the Explorer behaviour.
struct GroupHeader: View {
    let title: String
    let count: Int
    @ObservedObject var ex: Explorer
    @State private var hovering = false

    private var collapsed: Bool { ex.collapsedGroups.contains(title) }

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Win.textSecondary)
            Text(title)
                .font(Win.body(12, weight: .semibold))
                .foregroundStyle(Win.text)
            Text(trp(count, "%@ item", "%@ items"))
                .font(Win.body(11))
                .foregroundStyle(Win.textSecondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(hovering ? Win.subtleHover : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture { ex.toggleGroup(title) }
        .onHover { hovering = $0 }
    }
}

struct EmptyFolderView: View {
    @ObservedObject var ex: Explorer
    @ObservedObject var menus: MenuController
    var body: some View {
        VStack(spacing: 10) {
            Text(message)
                .font(Win.body(12))
                .foregroundStyle(Win.textSecondary)
                .multilineTextAlignment(.center)
            if ex.tab.issue == .denied, !ex.tab.searching {
                WinDialogButton(title: tr("Open Privacy settings")) {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                }
            }
            if ex.tab.issue != nil, !ex.tab.searching {
                WinDialogButton(title: tr("Try again")) { ex.reload() }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }

    private var message: String {
        if ex.tab.searching { return tr("No items match your search.") }
        switch ex.tab.issue {
        case .denied: return tr("You don't have permission to open this folder.\nTo browse protected folders, turn on Full Disk Access for File Explorer.")
        case .missing: return tr("This folder is no longer available. It may have been moved, deleted or disconnected.")
        case .failed(let message): return message
        case nil: return tr("This folder is empty.")
        }
    }
}

// MARK: - Selection & activation helpers shared by every view mode

/// The modifier keys that were held when the mouse button last went down.
///
/// SwiftUI resolves a single tap only once the double-click window has passed,
/// and `NSEvent.modifierFlags` reports the keyboard as it is *then*. A click
/// is a press followed immediately by a release, so by the time the handler
/// runs a quick `Shift`+click has already let go of `Shift` — the modifier was
/// gone and the click merely re-selected the item instead of extending the
/// selection. Windows and the Finder read the keys with the press, and so does
/// this.
final class ClickModifiers {
    static let shared = ClickModifiers()

    private(set) var atPress: NSEvent.ModifierFlags = []
    /// 2 for the second press of a double-click, as AppKit counts it.
    private(set) var clickCount = 1
    private var monitor: Any?

    func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            self?.note(event)
            return event
        }
    }

    /// Records the modifiers of a press. Only presses are reported: a release
    /// or a modifier key-up must not clear them, or the tap that follows the
    /// click would see an empty keyboard again.
    func note(_ event: NSEvent) {
        atPress = event.modifierFlags
        clickCount = event.clickCount
    }
}

/// What a click on an item means, decided from the modifiers captured at
/// press time.
enum ItemClick {
    static let selectionModifiers: NSEvent.ModifierFlags = [.shift, .control, .command]
    /// A slow-click rename waiting out the double-click interval.
    static var pendingRename: DispatchWorkItem?
    private static var lastTap: (id: String, at: TimeInterval)?

    /// Whether this tap completes a double-click on `id`. AppKit's click
    /// count is the first answer; the tap history backs it up for presses
    /// that arrive without one (synthesized events, assistive devices).
    static func isDoubleClick(on id: String) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        if ClickModifiers.shared.clickCount >= 2
            || (lastTap.map { $0.id == id && now - $0.at <= NSEvent.doubleClickInterval } ?? false) {
            lastTap = nil
            return true
        }
        lastTap = (id, now)
        return false
    }

    /// A second plain click on a name that is already the sole selection starts
    /// an in-place rename, the way Explorer and the Finder do it. A click with
    /// a modifier extends or toggles the selection instead, a click on one item
    /// of a multi-selection just collapses it, and a double-click still opens.
    /// `freshlyCommitted` marks the click that merely closed a rename from the
    /// outside; reopening the edit on the spot is not what it means.
    static func startsRename(modifiers: NSEvent.ModifierFlags,
                             isSoleSelection: Bool,
                             editing: String?,
                             menuOpen: Bool,
                             freshlyCommitted: Bool = false) -> Bool {
        guard isSoleSelection, editing == nil, !menuOpen, !freshlyCommitted else { return false }
        return modifiers.intersection(selectionModifiers).isEmpty
    }
}

struct ItemInteraction: ViewModifier {
    // Not observed: the body only hands these to gesture closures, which read
    // the live state when they fire. Observing them redrew every visible row
    // on every click.
    let ex: Explorer
    let menus: MenuController
    let item: FileItem
    @State private var dropTargeted = false

    private var acceptsDrop: Bool { item.isDirectory && !item.isPackage }

    func body(content: Content) -> some View {
        content
            .marqueeItem(item.id)
            .dropHighlight(dropTargeted)
            .contentShape(Rectangle())
            // One tap gesture, not a count-2 one stacked on a count-1 one:
            // SwiftUI holds the single tap back for the whole double-click
            // interval to rule out a second click, and the selection lagged
            // visibly behind every click. AppKit's click count tells the two
            // apart on the spot; only the slow-click rename waits, so a
            // double-click on a selected item opens it instead.
            .onTapGesture {
                ItemClick.pendingRename?.cancel()
                ItemClick.pendingRename = nil
                if ItemClick.isDoubleClick(on: item.id) { ex.open(item); return }
                let f = ClickModifiers.shared.atPress
                if ItemClick.startsRename(modifiers: f,
                                          isSoleSelection: ex.tab.selection == [item.id],
                                          editing: ex.tab.editing,
                                          menuOpen: MenuController.anyOpen,
                                          freshlyCommitted: ex.freshRenameCommit) {
                    let work = DispatchWorkItem { [weak ex] in
                        ItemClick.pendingRename = nil
                        guard let ex, ex.tab.selection == [item.id] else { return }
                        ex.beginRename(item)
                    }
                    ItemClick.pendingRename = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval, execute: work)
                } else {
                    ex.select(item, extend: f.contains(.shift),
                              toggle: f.contains(.control) || f.contains(.command))
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(ex.tab.selection.contains(item.id) ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { ex.open(item) }
            .accessibilityAction(named: Text(tr("Select"))) { ex.select(item, extend: false, toggle: false) }
            .onRightClick(middle: acceptsDrop ? { ex.openTab(.folder(item.url)) } : nil) { p in
                if !ex.tab.selection.contains(item.id) {
                    ex.select(item, extend: false, toggle: false)
                }
                menus.show(id: "item", anchor: .zero,
                           entries: ContextMenus.item(ex),
                           width: 260,
                           iconRow: ContextMenus.iconRow(ex),
                           point: p)
            }
            .onDrag {
                if !ex.tab.selection.contains(item.id) {
                    ex.select(item, extend: false, toggle: false)
                }
                return DragSelection.begin(item.url, selection: ex.selectedItems.map(\.url))
            }
            .onDrop(of: [.fileURL], isTargeted: acceptsDrop ? $dropTargeted : nil) { providers in
                guard acceptsDrop else { return false }
                dropTargeted = false
                return DropHandler.handle(providers: providers, into: item.url, ex: ex, modifiers: NSEvent.modifierFlags)
            }
    }
}

/// The accent wash and outline Explorer paints on whatever you are about to
/// drop onto.
struct DropHighlight: ViewModifier {
    static var forceOn = false
    let active: Bool
    var radius: CGFloat = 4

    func body(content: Content) -> some View {
        content
            .background(WinRR(radius: radius).fill(Win.accent.opacity((active || DropHighlight.forceOn) ? 0.22 : 0)))
            .overlay(
                WinRR(radius: radius)
                    .strokeBorder(Win.accent.opacity((active || DropHighlight.forceOn) ? 0.95 : 0), lineWidth: 1.5)
                    .allowsHitTesting(false)
            )
            .scaleEffect((active || DropHighlight.forceOn) ? 1.012 : 1)
            .animation(.easeOut(duration: 0.15), value: active)
    }
}

extension View {
    func dropHighlight(_ active: Bool, radius: CGFloat = 4) -> some View {
        modifier(DropHighlight(active: active, radius: radius))
    }
}

extension View {
    func itemInteraction(_ ex: Explorer, _ menus: MenuController, _ item: FileItem) -> some View {
        modifier(ItemInteraction(ex: ex, menus: menus, item: item))
    }
}

// MARK: - Details view

/// What a row draws from the pane's state, handed down as plain values: a
/// click then redraws only the rows whose flags changed, instead of every row
/// observing the whole Explorer and redrawing on any change in the window.
struct RowFlags: Equatable {
    var selected = false
    var editing = false
    var cutOut = false
}

extension Explorer {
    func flags(_ item: FileItem) -> RowFlags {
        RowFlags(selected: tab.selection.contains(item.id),
                 editing: tab.editing == item.id,
                 cutOut: !Clipboard.cutPaths.isEmpty && Clipboard.cutPaths.contains(item.url.path))
    }
}

struct DetailsView: View {
    @ObservedObject var ex: Explorer
    @ObservedObject var menus: MenuController
    @ObservedObject var prefs = Prefs.shared

    /// The name column is each pane's own; it stretches with the window.
    @State private var nameWidth: CGFloat = CGFloat(Prefs.shared.columnWidths["name"] ?? 300)

    private var rowHeight: CGFloat { prefs.compactMode ? 24 : 32 }

    var body: some View {
        GeometryReader { geo in
            content(columns: DetailColumns(available: geo.size.width, preferredName: nameWidth,
                                           shown: prefs.detailColumns, widths: prefs.columnWidths))
        }
    }

    private func content(columns: DetailColumns) -> some View {
        VStack(spacing: 0) {
            header(columns: columns)
            Divider().overlay(Win.divider)
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(ex.displayGroups) { group in
                            if !group.title.isEmpty {
                                GroupHeader(title: group.title, count: group.items.count, ex: ex)
                                    .id(group.title)
                            }
                            if !ex.collapsedGroups.contains(group.title) {
                                ForEach(group.items) { item in
                                    DetailsRow(ex: ex, menus: menus, item: item, flags: ex.flags(item),
                                               height: rowHeight, columns: columns)
                                        .id(item.id)
                                }
                            }
                        }
                        Color.clear.frame(height: 40)
                    }
                    .padding(.horizontal, 4)
                    .padding(.top, 2)
                }
                .id(ex.scrollKey)
                .marqueeZone(ex)
                .onChange(of: ex.tab.scrollTarget) { _, target in
                    if let t = target { withAnimation(.linear(duration: 0.08)) { proxy.scrollTo(t, anchor: .center) } }
                }
            }
        }
    }

    private func header(columns: DetailColumns) -> some View {
        HStack(spacing: 0) {
            ColumnHeader(title: tr("Name"), key: .name,
                         width: Binding(get: { nameWidth },
                                        set: { nameWidth = $0; prefs.columnWidths["name"] = Double($0) }),
                         effective: columns.name, ex: ex, leading: 34, fit: { fit(nil) })
            ForEach(columns.others, id: \.column) { c in
                ColumnHeader(title: c.column.sort.label, key: c.column.sort,
                             width: Binding(get: { c.width },
                                            set: { prefs.columnWidths[c.column.rawValue] = Double($0) }),
                             ex: ex, trailing: c.column == .size, fit: { fit(c.column) })
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .frame(height: 28)
        .contentShape(Rectangle())
        .onRightClick { p in
            menus.show(id: "columns", anchor: .zero, entries: columnMenu, width: 230, point: p)
        }
    }

    private var columnMenu: [MenuEntry] {
        var entries = DetailColumn.allCases.map { c in
            MenuEntry(title: c.sort.label, checked: prefs.detailColumns.contains(c)) {
                if prefs.detailColumns.remove(c) == nil { prefs.detailColumns.insert(c) }
            }
        }
        entries.append(.sep())
        entries.append(MenuEntry(title: tr("Size all columns to fit")) {
            fit(nil); prefs.detailColumns.forEach { fit($0) }
        })
        entries.append(MenuEntry(title: tr("Reset columns")) {
            prefs.detailColumns = Set(DetailColumn.standard); prefs.columnWidths = [:]; nameWidth = 300
        })
        return entries
    }

    /// Widens or narrows a column to its longest text (nil is the name).
    private func fit(_ column: DetailColumn?) {
        let font = NSFont.systemFont(ofSize: 12)
        // The longest strings by length decide; measuring every one of tens of
        // thousands of rows would freeze the click.
        let texts = ex.tab.items.map { column?.text($0) ?? $0.displayName }
            .sorted { $0.count > $1.count }.prefix(50)
        let widest = texts.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        if let column { prefs.columnWidths[column.rawValue] = Double(max(60, widest + 22)) }
        else { nameWidth = max(DetailColumns.minimumName, widest + 60); prefs.columnWidths["name"] = Double(nameWidth) }
    }
}

struct ColumnHeader: View {
    let title: String
    let key: SortKey
    @Binding var width: CGFloat
    /// The width actually used for layout, which may be clamped to fit.
    var effective: CGFloat? = nil
    @ObservedObject var ex: Explorer
    var leading: CGFloat = 10
    var trailing: Bool = false
    var fit: () -> Void = {}
    @State private var hovering = false
    /// Column drags read translation from gesture start, so the width at
    /// grab time must be remembered; adding translation to the live value
    /// each event compounds it.
    @State private var dragBase: CGFloat?

    var body: some View {
        HStack(spacing: 0) {
            ZStack(alignment: .top) {
                HStack(spacing: 0) {
                    if trailing { Spacer(minLength: 0) }
                    Text(title)
                        .font(Win.body(12))
                        .foregroundStyle(Win.textSecondary)
                        .lineLimit(1)
                    if !trailing { Spacer(minLength: 0) }
                }
                .padding(.leading, trailing ? 6 : leading)
                .padding(.trailing, trailing ? 10 : 6)

                if ex.sortKey == key {
                    Glyph(icon: ex.sortAscending ? .sortAsc : .sortDesc,
                          size: 10, color: Win.accent)
                        .offset(y: -3)
                }
            }
            .frame(width: effective ?? width, height: 26)
            .background(WinRR(radius: 4).fill(hovering ? Win.subtleHover : .clear))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onTapGesture {
                if ex.sortKey == key { ex.sortAscending.toggle() }
                else { ex.sortKey = key; ex.sortAscending = true }
            }
            .accessibleButton(title, selected: ex.sortKey == key) {
                if ex.sortKey == key { ex.sortAscending.toggle() } else { ex.sortKey = key }
            }

            Rectangle()
                .fill(Color.clear)
                .frame(width: 6, height: 20)
                .overlay(Rectangle().fill(Win.divider).frame(width: 1))
                .contentShape(Rectangle())
                .onHover { NSCursor.resizeLeftRight.set(); if !$0 { NSCursor.arrow.set() } }
                .onTapGesture(count: 2, perform: fit)
                .gesture(DragGesture()
                    .onChanged { g in
                        let base = dragBase ?? effective ?? width
                        dragBase = base
                        width = max(60, base + g.translation.width)
                    }
                    .onEnded { _ in dragBase = nil })
        }
    }
}

/// A column of the Details view, beside the name. Declared in display order.
enum DetailColumn: String, CaseIterable {
    case modified, type, size, created, tags, permissions

    static let standard: [DetailColumn] = [.modified, .type, .size]
    /// Which ones survive as the pane narrows, most useful first.
    static let priority: [DetailColumn] = [.modified, .size, .type, .created, .tags, .permissions]

    var sort: SortKey {
        switch self {
        case .modified: return .modified
        case .type: return .type
        case .size: return .size
        case .created: return .created
        case .tags: return .tags
        case .permissions: return .permissions
        }
    }

    var standardWidth: CGFloat {
        switch self {
        case .modified, .created: return 150
        case .type: return 140
        case .size: return 90
        case .tags: return 120
        case .permissions: return 100
        }
    }

    func text(_ item: FileItem) -> String {
        switch self {
        case .modified: return item.modifiedText
        case .type: return item.typeName
        case .size:
            return item.isDirectory && !item.isPackage && Prefs.shared.folderSizes ? FolderSizes.shared.text(item) : item.sizeText
        case .created: return item.createdText
        case .tags: return item.tags.map(Tags.name).joined(separator: ", ")
        case .permissions: return item.permissionsText
        }
    }
}

/// Which columns the Details view has room for. Columns drop out as the pane
/// narrows rather than overflowing it, which would shove the whole window
/// layout sideways.
struct DetailColumns: Equatable {
    static let minimumName: CGFloat = 120
    static let padding: CGFloat = 26

    struct Fitted: Equatable { let column: DetailColumn; let width: CGFloat }

    var name: CGFloat
    var others: [Fitted] = []

    init(available: CGFloat, preferredName: CGFloat, shown: Set<DetailColumn>, widths: [String: Double] = [:]) {
        var remaining = available - DetailColumns.padding
        var kept: [DetailColumn: CGFloat] = [:]
        for column in DetailColumn.priority where shown.contains(column) {
            let width = widths[column.rawValue].map { CGFloat($0) } ?? column.standardWidth
            guard remaining >= DetailColumns.minimumName + width else { continue }
            kept[column] = width
            remaining -= width
        }
        others = DetailColumn.allCases.compactMap { c in kept[c].map { Fitted(column: c, width: $0) } }
        name = max(DetailColumns.minimumName, min(preferredName, remaining))
    }

    func has(_ column: DetailColumn) -> Bool { others.contains { $0.column == column } }

    /// Everything the row will actually lay out, padding included.
    var totalWidth: CGFloat { name + others.reduce(0) { $0 + $1.width } + DetailColumns.padding }
}

struct DetailsRow: View {
    let ex: Explorer
    let menus: MenuController
    let item: FileItem
    let flags: RowFlags
    let height: CGFloat
    let columns: DetailColumns
    @State private var hovering = false
    @ObservedObject private var prefs = Prefs.shared
    @ObservedObject private var folderSizes = FolderSizes.shared

    private var selected: Bool { flags.selected }
    private var cutOut: Bool { flags.cutOut }

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 10) {
                if prefs.itemCheckBoxes {
                    WinCheckbox(checked: selected) {
                        ex.select(item, extend: false, toggle: true)
                    }
                }
                ItemIcon(item: item, size: 16)
                    .opacity(cutOut ? 0.45 : 1)
                if flags.editing {
                    RenameField(ex: ex, item: item)
                        .frame(height: 20)
                } else {
                    Text(item.displayName)
                        .font(Win.body(12))
                        .foregroundStyle(item.isHidden ? Win.textTertiary : Win.text)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .opacity(cutOut ? 0.45 : 1)
                        .layoutPriority(1)
                    if let sub = ex.flatSubfolder(item), !sub.isEmpty {
                        Text(sub)
                            .font(Win.body(11)).foregroundStyle(Win.textTertiary)
                            .lineLimit(1).truncationMode(.head)
                    }
                    TagDots(tags: item.tags)
                }
            }
            .padding(.leading, 10)
            .frame(width: columns.name, alignment: .leading)

            ForEach(columns.others, id: \.column) { c in
                Text(c.column.text(item))
                    .font(c.column == .permissions ? .system(size: 11, design: .monospaced) : Win.body(12))
                    .foregroundStyle(Win.textSecondary)
                    .lineLimit(1)
                    .padding(c.column == .size ? .trailing : .leading, c.column == .size ? 10 : 6)
                    .frame(width: c.width, alignment: c.column == .size ? .trailing : .leading)
            }

            Spacer(minLength: 0)
        }
        .frame(height: height)
        .background(
            WinRR(radius: 4).fill(
                selected ? (hovering ? Win.selectedHover : Win.selected)
                         : (hovering ? Win.subtleHover : .clear))
        )
        .onHover { hovering = $0 }
        .itemInteraction(ex, menus, item)
    }
}

struct RenameField: View {
    @ObservedObject var ex: Explorer
    let item: FileItem
    @State private var text: String = ""

    var body: some View {
        WinField(text: $text, fontSize: 12,
                 selectStem: !item.isDirectory,
                 selectAll: item.isDirectory,
                 onCommit: { s in ex.commitRename(item, to: s) },
                 onCancel: { ex.tab.editing = nil },
                 commitOnBlur: true)
            .padding(.horizontal, 4)
            .background(WinRR(radius: 3).fill(Win.fieldFocus))
            .overlay(WinRR(radius: 3).stroke(Win.accent, lineWidth: 1))
            .onAppear { text = Prefs.shared.showExtensions ? item.name : item.displayName }
    }
}

// MARK: - Icon grid

struct IconGridView: View {
    @ObservedObject var ex: Explorer
    @ObservedObject var menus: MenuController
    @ObservedObject var prefs = Prefs.shared

    var body: some View {
        let cell = ex.viewMode.cellSize
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(ex.displayGroups) { group in
                        if !group.title.isEmpty {
                            GroupHeader(title: group.title, count: group.items.count, ex: ex)
                                .id(group.title)
                        }
                        if !ex.collapsedGroups.contains(group.title) {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: cell.width, maximum: cell.width * 1.4),
                                                         spacing: 4, alignment: .top)],
                                      alignment: .leading, spacing: 4) {
                                ForEach(group.items) { item in
                                    IconCell(ex: ex, menus: menus, item: item, flags: ex.flags(item),
                                             size: ex.viewMode.iconSize, cell: cell)
                                        .id(item.id)
                                }
                            }
                            .padding(.bottom, 6)
                        }
                    }
                }
                .padding(12)
            }
            .id(ex.scrollKey)
            .marqueeZone(ex)
            .onChange(of: ex.tab.scrollTarget) { _, t in
                if let t { proxy.scrollTo(t, anchor: .center) }
            }
        }
    }
}

struct IconCell: View {
    let ex: Explorer
    let menus: MenuController
    let item: FileItem
    let flags: RowFlags
    let size: CGFloat
    let cell: CGSize
    @State private var hovering = false
    @ObservedObject private var prefs = Prefs.shared

    private var selected: Bool { flags.selected }
    private var cutOut: Bool { flags.cutOut }

    var body: some View {
        VStack(spacing: 6) {
            ItemIcon(item: item, size: size)
                .opacity(cutOut ? 0.45 : 1)
                .overlay(alignment: .bottomTrailing) { TagDots(tags: item.tags) }
            if flags.editing {
                RenameField(ex: ex, item: item).frame(height: 20).padding(.horizontal, 4)
            } else {
                Text(item.displayName)
                    .font(Win.body(12))
                    .foregroundStyle(Win.text)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .padding(.horizontal, 4)
                    .opacity(cutOut ? 0.45 : 1)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 10)
        .frame(width: cell.width, height: cell.height)
        .background(
            WinRR(radius: 4).fill(
                selected ? (hovering ? Win.selectedHover : Win.selected)
                         : (hovering ? Win.subtleHover : .clear))
        )
        .overlay(alignment: .topLeading) {
            if prefs.itemCheckBoxes && (hovering || selected) {
                WinCheckbox(checked: selected) {
                    ex.select(item, extend: false, toggle: true)
                }
                .padding(6)
            }
        }
        .onHover { hovering = $0 }
        .itemInteraction(ex, menus, item)
    }
}

// MARK: - List view (columns flow top-to-bottom, as in Explorer)

struct ListFlowView: View {
    @ObservedObject var ex: Explorer
    @ObservedObject var menus: MenuController

    var body: some View {
        GeometryReader { geo in
            let rowH: CGFloat = 22
            let perColumn = max(1, Int((geo.size.height - 24) / rowH))
            let columns = stride(from: 0, to: ex.tab.items.count, by: perColumn).map {
                Array(ex.tab.items[$0..<min($0 + perColumn, ex.tab.items.count)])
            }
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(columns.enumerated()), id: \.offset) { _, col in
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(col) { item in
                                SmallRow(ex: ex, menus: menus, item: item, flags: ex.flags(item), width: 220, height: rowH)
                            }
                        }
                        .frame(width: 220)
                    }
                }
                .padding(12)
            }
            .id(ex.scrollKey)
            .marqueeZone(ex)
        }
    }
}

struct SmallRow: View {
    let ex: Explorer
    let menus: MenuController
    let item: FileItem
    let flags: RowFlags
    let width: CGFloat
    let height: CGFloat
    @State private var hovering = false
    private var selected: Bool { flags.selected }

    var body: some View {
        HStack(spacing: 8) {
            ItemIcon(item: item, size: 16)
            if flags.editing {
                RenameField(ex: ex, item: item).frame(height: 18)
            } else {
                Text(item.displayName)
                    .font(Win.body(12)).foregroundStyle(Win.text)
                    .lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .frame(width: width, height: height)
        .background(WinRR(radius: 4).fill(selected ? Win.selected : (hovering ? Win.subtleHover : .clear)))
        .onHover { hovering = $0 }
        .itemInteraction(ex, menus, item)
    }
}

// MARK: - Tiles / Content

struct TilesView: View {
    @ObservedObject var ex: Explorer
    @ObservedObject var menus: MenuController
    let mode: ViewMode

    var body: some View {
        ScrollView(.vertical) {
            if mode == .tiles {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 230, maximum: 320), spacing: 6)],
                          alignment: .leading, spacing: 6) {
                    ForEach(ex.tab.items) { item in
                        TileCell(ex: ex, menus: menus, item: item, flags: ex.flags(item))
                    }
                }
                .padding(12)
            } else {
                LazyVStack(spacing: 2) {
                    ForEach(ex.tab.items) { item in
                        ContentRow(ex: ex, menus: menus, item: item, flags: ex.flags(item))
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
        }
        .id(ex.scrollKey)
        .marqueeZone(ex)
    }
}

struct TileCell: View {
    let ex: Explorer
    let menus: MenuController
    let item: FileItem
    let flags: RowFlags
    @State private var hovering = false
    private var selected: Bool { flags.selected }

    var body: some View {
        HStack(spacing: 10) {
            ItemIcon(item: item, size: 48)
            VStack(alignment: .leading, spacing: 2) {
                if flags.editing {
                    RenameField(ex: ex, item: item).frame(height: 20)
                } else {
                    Text(item.displayName).font(Win.body(12)).foregroundStyle(Win.text).lineLimit(1)
                }
                Text(item.typeName).font(Win.body(11)).foregroundStyle(Win.textSecondary).lineLimit(1)
                if !item.sizeText.isEmpty {
                    Text(item.sizeText).font(Win.body(11)).foregroundStyle(Win.textTertiary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .frame(height: 72)
        .background(WinRR(radius: 4).fill(selected ? Win.selected : (hovering ? Win.subtleHover : .clear)))
        .onHover { hovering = $0 }
        .itemInteraction(ex, menus, item)
    }
}

struct ContentRow: View {
    let ex: Explorer
    let menus: MenuController
    let item: FileItem
    let flags: RowFlags
    @State private var hovering = false
    private var selected: Bool { flags.selected }

    var body: some View {
        HStack(spacing: 12) {
            ItemIcon(item: item, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                if flags.editing {
                    RenameField(ex: ex, item: item).frame(height: 20)
                } else {
                    Text(item.displayName).font(Win.body(12)).foregroundStyle(Win.text).lineLimit(1)
                }
                Text(item.modifiedText).font(Win.body(11)).foregroundStyle(Win.textSecondary)
            }
            Spacer(minLength: 0)
            Text(item.sizeText).font(Win.body(11)).foregroundStyle(Win.textSecondary)
        }
        .padding(.horizontal, 10)
        .frame(height: 56)
        .background(WinRR(radius: 4).fill(selected ? Win.selected : (hovering ? Win.subtleHover : .clear)))
        .onHover { hovering = $0 }
        .itemInteraction(ex, menus, item)
    }
}

/// Finder tags as the overlapping colour dots the Finder draws after a name.
struct TagDots: View {
    let tags: [String]

    var body: some View {
        if !tags.isEmpty {
            HStack(spacing: -3) {
                ForEach(tags.prefix(3), id: \.self) { tag in
                    Circle()
                        .fill(Tags.color(tag).map { Color(nsColor: $0) } ?? Win.chrome)
                        .overlay(Circle().stroke(Tags.color(tag) == nil ? Win.textTertiary : Win.chrome, lineWidth: 1))
                        .frame(width: 9, height: 9)
                }
            }
            .help(tags.map(Tags.name).joined(separator: ", "))
        }
    }
}
