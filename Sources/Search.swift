import Foundation

/// What was typed in the search box, understood.
///
/// Plain words must all appear in the name. `*` and `?` make a word a mask.
/// `kind: ext: size: date: created: tag: content: regex:` narrow the rest, a
/// leading `-` excludes, and quotes keep spaces together.
struct SearchQuery {
    private struct Term {
        let negated: Bool
        /// A plain word, as opposed to a filter.
        var word = false
        let test: (FileItem) -> Bool
    }
    private var terms: [Term] = []
    /// Text to look for inside the files; all must be found.
    private(set) var contents: [String] = []
    /// The plain words, for asking Spotlight as well.
    private(set) var words: [String] = []
    /// Hidden terms only make sense together with what the walk lists.
    var isEmpty: Bool { terms.isEmpty && contents.isEmpty }

    static let keys = ["kind", "ext", "size", "date", "created", "tag", "content", "regex"]

    init(_ text: String, now: Date = Date()) {
        for token in Self.tokens(text) {
            let negated = token.hasPrefix("-") && token.count > 1
            let body = negated ? String(token.dropFirst()) : token
            let parts = body.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            if parts.count == 2, let key = Self.key(parts[0]) {
                let value = parts[1]
                // Still being typed: "size:" narrows nothing yet.
                guard !value.isEmpty else { continue }
                if key == "content" { if !negated { contents.append(value) }; continue }
                if let test = Self.test(key, value, now: now) { terms.append(Term(negated: negated, test: test)) }
                continue
            }
            let mask = body.contains { "*?".contains($0) }
            if !negated && !mask { words.append(body) }
            terms.append(Term(negated: negated, word: !negated && !mask) {
                mask ? fnmatch(body, $0.name, FNM_CASEFOLD) == 0
                    : $0.name.range(of: body, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            })
        }
    }

    /// `ignoringWords` leaves only the filters, for files found by their text.
    func matches(_ item: FileItem, ignoringWords: Bool = false) -> Bool {
        terms.allSatisfy { (ignoringWords && $0.word) || $0.test(item) != $0.negated }
    }

    private static func key(_ raw: String) -> String? {
        let k = raw.lowercased()
        return k == "modified" ? "date" : (keys.contains(k) ? k : nil)
    }

    /// Splits on spaces, except inside double quotes, which are dropped.
    static func tokens(_ text: String) -> [String] {
        var out: [String] = [], current = "", quoted = false
        for ch in text {
            if ch == "\"" { quoted.toggle() }
            else if ch.isWhitespace && !quoted { if !current.isEmpty { out.append(current); current = "" } }
            else { current.append(ch) }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    private static func test(_ key: String, _ value: String, now: Date) -> ((FileItem) -> Bool)? {
        let options = value.split(separator: ",").map { $0.lowercased() }
        switch key {
        case "kind": return { item in options.contains { Explorer.matchesFilter(item, $0) } }
        case "ext":
            let wanted = Set(options.map { $0.hasPrefix(".") ? String($0.dropFirst()) : $0 })
            return { !$0.isDirectory && wanted.contains($0.ext.lowercased()) }
        case "tag": return { item in item.tags.contains { t in options.contains { Tags.name(t).lowercased().contains($0) } } }
        case "size":
            guard let r = range(value, parse: { bytes($0).map { $0...$0 } }) else { return nil }
            return { !$0.isDirectory && r.contains($0.size) }
        case "date", "created":
            guard let r = range(value, parse: { dates($0, now: now) }) else { return nil }
            return { r.contains(key == "date" ? $0.modified : $0.created) }
        case "regex":
            guard let re = try? NSRegularExpression(pattern: value, options: .caseInsensitive) else { return { _ in false } }
            return { re.firstMatch(in: $0.name, range: NSRange($0.name.startIndex..., in: $0.name)) != nil }
        default: return nil
        }
    }

    /// `>x`, `<x`, `a..b` or `x`, each side being a span of its own (a day, a year).
    private static func range<T: Comparable>(_ text: String, parse: (String) -> ClosedRange<T>?) -> Bounds<T>? {
        if text.hasPrefix(">") { return parse(String(text.dropFirst())).map { Bounds(above: $0.upperBound) } }
        if text.hasPrefix("<") { return parse(String(text.dropFirst())).map { Bounds(below: $0.lowerBound) } }
        if let dots = text.range(of: "..") {
            guard let a = parse(String(text[..<dots.lowerBound])), let b = parse(String(text[dots.upperBound...])) else { return nil }
            return Bounds(from: a.lowerBound, to: b.upperBound)
        }
        return parse(text).map { Bounds(from: $0.lowerBound, to: $0.upperBound) }
    }

    struct Bounds<T: Comparable> {
        var above: T?, below: T?, from: T?, to: T?
        func contains(_ v: T) -> Bool {
            above.map { v > $0 } ?? true && below.map { v < $0 } ?? true && from.map { v >= $0 } ?? true && to.map { v <= $0 } ?? true
        }
    }

    /// "10mb", "1.5 GB", "300k", "0". Same 1024 steps the Size column shows.
    static func bytes(_ text: String) -> Int64? {
        let t = text.lowercased().replacingOccurrences(of: ",", with: ".").filter { !$0.isWhitespace }
        let digits = t.prefix { $0.isNumber || $0 == "." }
        guard let n = Double(digits) else { return nil }
        let units = ["": 0, "b": 0, "k": 1, "kb": 1, "m": 2, "mb": 2, "g": 3, "gb": 3, "t": 4, "tb": 4]
        guard let power = units[String(t.dropFirst(digits.count))] else { return nil }
        let value = n * pow(1024, Double(power))
        return value < 9e18 ? Int64(value) : nil
    }

    /// "today", "yesterday", "week", "month", "year", "7d", "2026", "2026-03", "2026-03-15".
    static func dates(_ text: String, now: Date) -> ClosedRange<Date>? {
        let cal = Calendar.current, t = text.lowercased()
        func span(_ unit: Calendar.Component, _ date: Date) -> ClosedRange<Date>? {
            cal.dateInterval(of: unit, for: date).map { $0.start...$0.end.addingTimeInterval(-0.001) }
        }
        switch t {
        case "today": return span(.day, now)
        case "yesterday": return cal.date(byAdding: .day, value: -1, to: now).flatMap { span(.day, $0) }
        case "week": return span(.weekOfYear, now)
        case "month": return span(.month, now)
        case "year": return span(.year, now)
        default: break
        }
        if t.hasSuffix("d"), let n = Int(t.dropLast()), let from = cal.date(byAdding: .day, value: -n, to: now) { return min(from, now)...now }
        let p = t.split(separator: "-").map { Int($0) }
        guard let year = p.first ?? nil, (1900...9999).contains(year), p.count <= 3, !p.contains(nil) else { return nil }
        guard let date = cal.date(from: DateComponents(year: year, month: p.count > 1 ? p[1] : 1, day: p.count > 2 ? p[2] : 1)) else { return nil }
        return span([.year, .month, .day][p.count - 1], date)
    }

    /// Reads a file for `contents`. Documents whose text is not stored as such
    /// (PDF, Word) come from Spotlight instead.
    func foundInside(_ item: FileItem) -> Bool {
        // chisle: whole-file read, 8 MB cap; stream it if big logs matter.
        guard !item.isDirectory, item.size > 0, item.size <= 8 << 20,
              let data = try? Data(contentsOf: item.url, options: .mappedIfSafe),
              !data.prefix(1024).contains(0) else { return false }
        let text = String(decoding: data, as: UTF8.self)
        return contents.allSatisfy { text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }
}

/// A search kept in the navigation pane.
struct SavedSearch: Codable, Hashable, Identifiable {
    var query: String
    var folder: String
    var id: String { folder + "\n" + query }

    static var all: [SavedSearch] {
        get { Store.defaults.data(forKey: "savedSearches").flatMap { try? JSONDecoder().decode([SavedSearch].self, from: $0) } ?? [] }
        set {
            Store.defaults.set(try? JSONEncoder().encode(newValue), forKey: "savedSearches")
            Settings.shared.objectWillChange.send()   // redraws the navigation pane
        }
    }
}

extension Explorer {
    static func matchesFilter(_ item: FileItem, _ filter: String) -> Bool {
        switch filter {
        case "folder": return item.isDirectory && !item.isPackage
        case "document": return [.pdf, .word, .excel, .powerpoint, .text, .code].contains(item.kind)
        case "image": return item.kind == .image
        case "video": return item.kind == .video
        case "audio", "music": return item.kind == .audio
        case "archive": return item.kind == .archive
        case "app": return item.kind == .app || item.kind == .executable
        case "code": return item.kind == .code
        case "pdf": return item.kind == .pdf
        default: return false
        }
    }

    func updateSearch(_ text: String) {
        tab.search = text
        searchWork?.cancel()
        searchRunning = false
        guard !text.isEmpty else {
            tab.searching = false
            reload()
            return
        }
        let query = SearchQuery(text)
        guard !query.isEmpty else { return }
        let everywhere = tab.location == .home || tab.location == .thisPC
        let folder = everywhere ? nil : currentDirectory ?? Places.home, remote = remote
        let showHidden = Prefs.shared.showHidden
        let key = sortKey, asc = sortAscending, id = tab.id
        var work: DispatchWorkItem!
        work = DispatchWorkItem { [weak self] in
            var found: [FileItem] = []
            var seen = Set<String>()
            var lastShown = Date()
            var first = true
            func show(done: Bool) {
                let sorted = Loader.sort(found, by: key, ascending: asc), opening = first
                first = false
                lastShown = Date()
                DispatchQueue.main.async {
                    guard let self, !work.isCancelled, let i = self.tabs.firstIndex(where: { $0.id == id }),
                          self.tabs[i].search == text else { return }
                    self.tabs[i].searching = true
                    self.tabs[i].items = sorted
                    if opening { self.tabs[i].selection = [] }
                    self.searchRunning = !done
                }
            }
            // chisle: on a server only the folder on screen is searched.
            if let remote {
                found = ((try? SFTP.list(remote.server, remote.path, showHidden: showHidden).items) ?? []).filter { query.matches($0) }
                if !work.isCancelled { show(done: true) }
                return
            }
            func add(_ u: URL, tags: Bool, where fits: (FileItem) -> Bool) {
                guard found.count < Self.searchLimit, !seen.contains(u.path),
                      let item = Loader.item(at: u, tags: tags), fits(item) else { return }
                found.append(item); seen.insert(item.id)
            }
            let roots = Self.searchRoots(folder)
            // Spotlight goes first: it answers at once, and reads inside
            // documents a plain scan cannot, while walking a disk takes time.
            func ask(_ word: String, _ field: Spotlight.Field, where fits: (FileItem) -> Bool) {
                for root in roots where !work.isCancelled {
                    for u in Spotlight.find(word, field, in: root) where showHidden || !u.path.dropFirst(root.path.count).contains("/.") {
                        add(u, tags: true, where: fits)
                    }
                    if !found.isEmpty { show(done: false) }
                }
            }
            for word in query.contents { ask(word, .text) { query.matches($0) } }
            if query.contents.isEmpty, let word = query.words.first {
                ask(word, .name) { query.matches($0) }
                // A plain word also finds files that contain it, as in Explorer.
                if query.words.count == 1 { ask(word, .text) { query.matches($0, ignoringWords: true) } }
            }
            // Shares and system volumes met on the way wait until the end, as a
            // server may be slow or off. This PC is about local drives only.
            let aside = Set(Mounts.table().filter { !$0.isLocal || !$0.isBrowsable }.map(\.path))
            var queue = roots, walked = Set<String>()
            while !work.isCancelled, found.count < Self.searchLimit, !queue.isEmpty {
                let root = queue.removeFirst()
                guard walked.insert(root.path).inserted else { continue }
                let tags = !Loader.isRemote(root)
                let walker = FileManager.default.enumerator(
                    at: root, includingPropertiesForKeys: Loader.keys,
                    options: showHidden ? [] : [.skipsHiddenFiles], errorHandler: { _, _ in true })
                while !work.isCancelled, found.count < Self.searchLimit, let u = walker?.nextObject() as? URL {
                    autoreleasepool {
                        let later = aside.contains(u.path)
                        if later || walked.contains(u.path) { walker?.skipDescendants() }
                        if later, !everywhere { queue.append(u) }
                        add(u, tags: tags && !later) { query.matches($0) && (query.contents.isEmpty || query.foundInside($0)) }
                    }
                    if Date().timeIntervalSince(lastShown) > 0.4 { show(done: false) }
                }
            }
            if !work.isCancelled { show(done: true) }
        }
        searchWork = work
        searchRunning = true
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    static let searchLimit = 10_000

    /// Where a search looks. A walk steps over links, so the folder comes with
    /// its own followed, plus the folders linked from directly inside it.
    /// Without a folder (Home, This PC): every local drive, home folder first.
    static func searchRoots(_ folder: URL?) -> [URL] {
        func real(_ path: String) -> String {
            guard !Mounts.isRemote(path), let p = realpath(path, nil) else { return Mounts.resolve(path).path }
            defer { free(p) }
            return String(cString: p)
        }
        func inside(_ path: String, _ parent: String) -> Bool {
            path == parent || path.hasPrefix(parent == "/" ? "/" : parent + "/")
        }
        var paths: [String]
        if let folder {
            let base = real(folder.path)
            paths = [base]
            if !Mounts.isRemote(base) {
                for entry in Mounts.entries(of: base) where !entry.isDirectory && !entry.name.hasPrefix(".") {
                    let link = (base as NSString).appendingPathComponent(entry.name)
                    guard (try? FileManager.default.destinationOfSymbolicLink(atPath: link)) != nil, !Mounts.isRemote(link) else { continue }
                    let target = real(link)
                    var isDirectory: ObjCBool = false
                    guard FileManager.default.fileExists(atPath: target, isDirectory: &isDirectory), isDirectory.boolValue,
                          !paths.contains(where: { inside(target, $0) || inside($0, target) }) else { continue }
                    paths.append(target)
                }
            }
        } else {
            paths = [real(Places.home.path)] + Loader.volumes().map(\.url.path).filter { $0 != "/" } + ["/"]
        }
        return paths.map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// Adds a filter to what is typed, or takes it out again.
    func toggleSearchTerm(_ term: String) {
        var parts = tab.search.split(separator: " ").map(String.init)
        if let i = parts.firstIndex(of: term) { parts.remove(at: i) }
        else {
            // One value per key: "date:today date:week" would match nothing.
            let key = term.prefix { $0 != ":" } + ":"
            parts.removeAll { $0.hasPrefix(key) }
            parts.append(term)
        }
        updateSearch(parts.joined(separator: " "))
    }

    func run(_ search: SavedSearch) {
        go(to: Mounts.url(search.folder))
        updateSearch(search.query)
    }

    func searchMenu() -> [MenuEntry] {
        func group(_ title: String, _ options: [(String, String)]) -> MenuEntry {
            MenuEntry(title: title, submenu: options.map { label, term in
                MenuEntry(title: label, checked: tab.search.split(separator: " ").contains(Substring(term))) { self.toggleSearchTerm(term) }
            })
        }
        var entries = [
            group(tr("Type"), [(tr("Folders"), "kind:folder"), (tr("Documents"), "kind:document"), (tr("Images"), "kind:image"),
                               (tr("Videos"), "kind:video"), (tr("Audio"), "kind:audio"), (tr("Archives"), "kind:archive"),
                               (tr("Applications"), "kind:app")]),
            group(tr("Date modified"), [(tr("Today"), "date:today"), (tr("Yesterday"), "date:yesterday"), (tr("This week"), "date:week"),
                                        (tr("This month"), "date:month"), (tr("This year"), "date:year")]),
            group(tr("Size"), [("< 1 MB", "size:<1mb"), ("> 10 MB", "size:>10mb"), ("> 100 MB", "size:>100mb"), ("> 1 GB", "size:>1gb")]),
            .sep(),
        ]
        if let folder = currentDirectory?.path, !tab.search.isEmpty {
            let current = SavedSearch(query: tab.search, folder: folder)
            entries.append(MenuEntry(title: tr("Save this search"), icon: .pin, enabled: !SavedSearch.all.contains(current)) {
                SavedSearch.all.append(current)
            })
        }
        entries.append(MenuEntry(title: tr("Search syntax…"), icon: .info) {
            self.sheet = .message(title: tr("Search syntax…"), text: """
                kind:image,video   ext:pdf,docx
                size:>10mb   size:1mb..5mb
                date:today   date:7d   date:2026-03   created:>2026
                tag:red   content:"text"   regex:^IMG_
                *.jpg   -draft   "two words"
                """)
        })
        return entries
    }
}
