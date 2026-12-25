import SwiftUI
import AppKit

/// Everything the app can do or open, one search away (Ctrl+Shift+P).
struct PaletteDialog: View {
    let ex: Explorer
    let onClose: () -> Void
    @State private var text = ""
    @State private var cursor = 0
    @State private var entries: [Entry] = []

    struct Entry: Identifiable {
        let id: String
        let title: String
        var detail = ""
        var icon: Icon = .chevronRight
        let run: () -> Void
    }

    private var hits: [Entry] {
        let query = text.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return Array(entries.prefix(60)) }
        return entries.compactMap { e in Palette.score(query, e.title).map { (e, $0) } }
            .sorted { $0.1 > $1.1 }.prefix(60).map(\.0)
    }

    private func run(_ entry: Entry) { onClose(); entry.run() }
    private func move(_ step: Int) { cursor = max(0, min(hits.count - 1, cursor + step)) }
    private func runCurrent() { if hits.indices.contains(cursor) { run(hits[cursor]) } }

    var body: some View {
        WinDialog(title: tr("Command palette"), width: 560, onClose: onClose) {
            VStack(spacing: 0) {
                WinField(text: $text, placeholder: tr("Type a command, a place or a folder"), fontSize: 14,
                         onCommit: { _ in runCurrent() }, onCancel: onClose)
                    .frame(height: 22).padding(.horizontal, 16).padding(.vertical, 12)
                Divider().overlay(Win.divider)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(hits.enumerated()), id: \.element.id) { i, entry in
                                HStack(spacing: 10) {
                                    Glyph(icon: entry.icon, size: 14, color: Win.textSecondary, weight: 1.15).frame(width: 18)
                                    Text(entry.title).font(Win.body(12)).foregroundStyle(Win.text).lineLimit(1)
                                    Spacer(minLength: 12)
                                    Text(entry.detail).font(Win.body(11)).foregroundStyle(Win.textTertiary)
                                        .lineLimit(1).truncationMode(.head)
                                }
                                .padding(.horizontal, 12).frame(height: 32)
                                .background(WinRR(radius: 4).fill(i == cursor ? Win.selected : .clear))
                                .contentShape(Rectangle())
                                .onTapGesture { run(entry) }
                                .accessibleButton(entry.title, selected: i == cursor) { run(entry) }
                                .id(entry.id)
                            }
                        }
                        .padding(6)
                    }
                    .frame(height: 340)
                    .onChange(of: cursor) { _, i in if hits.indices.contains(i) { proxy.scrollTo(hits[i].id) } }
                }
            }
            .dialogKey(.down) { move(1) }
            .dialogKey(.up) { move(-1) }
            .dialogKey(.primary, action: runCurrent)
        } footer: { EmptyView() }
        .onChange(of: text) { _, _ in cursor = 0 }
        .onAppear { entries = Palette.entries(ex) }
    }
}

enum Palette {
    static func entries(_ ex: Explorer) -> [PaletteDialog.Entry] {
        var out: [PaletteDialog.Entry] = []
        for c in Command.allCases where c != .commandPalette && c.isAvailable(ex) {
            out.append(.init(id: c.rawValue, title: c.title, detail: Settings.shared.display(for: c) ?? "") { Keys.perform(c, ex: ex) })
        }
        for w in Workspaces.all {
            out.append(.init(id: "workspace:" + w.name, title: w.name, detail: tr("Workspaces"), icon: .gridView) {
                if let model = AppState.shared.activeModel { Workspaces.restore(w, into: model) }
            })
        }
        var seen = Set<String>()
        func folder(_ url: URL, _ icon: Icon) {
            guard seen.insert(url.path).inserted else { return }
            out.append(.init(id: "go:" + url.path, title: Places.displayName(for: url), detail: url.path, icon: icon) { ex.go(to: url) })
        }
        for s in RemoteServers.recent {
            guard let l = SFTP.location(from: s.address) else { continue }
            out.append(.init(id: s.address, title: s.title, detail: s.address, icon: .network) { ex.go(to: l) })
        }
        for p in Places.quickAccess { if let u = p.url { folder(u, p.icon) } }
        for v in NavCache.shared.mounted() { folder(v.url, .drive) }
        for t in ex.tabs { for l in t.history.reversed() { if case .folder(let u) = l { folder(u, .folderOutline) } } }
        return out
    }

    /// How well `query` fits `title`, or nil if its letters are not all there
    /// in order. Whole phrases beat word starts, word starts beat scattered letters.
    static func score(_ query: String, _ title: String) -> Int? {
        let fold: (String) -> [Character] = { Array($0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)) }
        let q = fold(query).filter { $0 != " " }, t = fold(title)
        if String(t).contains(String(fold(query))) { return 1000 - t.count + (t.starts(with: q) ? 500 : 0) }
        var score = 0, i = 0, last = -2
        for (n, ch) in t.enumerated() where i < q.count && ch == q[i] {
            score += n == last + 1 ? 6 : (n == 0 || !t[n - 1].isLetter ? 8 : 1)
            last = n; i += 1
        }
        return i == q.count ? score - t.count / 8 : nil
    }
}
