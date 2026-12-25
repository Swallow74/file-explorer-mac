import AppKit

/// What the "New" menus offer: the built-in documents, plus whatever the user
/// keeps in the Templates folder.
enum NewFiles {
    static let templatesFolder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("File Explorer/Templates")

    static var templates: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: templatesFolder, includingPropertiesForKeys: nil,
                                                       options: .skipsHiddenFiles)) ?? [])
            .sorted { Loader.naturalLess($0.lastPathComponent, $1.lastPathComponent) }
    }

    static func menu(_ ex: Explorer) -> [MenuEntry] {
        let folder = MenuEntry(title: tr("Folder"), icon: .newFolder, shortcut: Settings.shared.display(for: .newFolder)) { ex.newFolder() }
        if ex.remote != nil { return [folder] }
        func document(_ title: String, _ name: String) -> MenuEntry {
            MenuEntry(title: title, icon: .document) { ex.newFile(named: name, contents: blank((name as NSString).pathExtension)) }
        }
        var entries = [
            folder,
            MenuEntry(title: tr("Shortcut"), icon: .link, enabled: !ex.tab.selection.isEmpty) { Keys.perform(.createShortcut, ex: ex) },
            .sep(),
            document(tr("Text Document"), "New Text Document.txt"),
            document(tr("Rich Text Document"), "New Rich Text Document.rtf"),
            document(tr("Microsoft Word Document"), "New Microsoft Word Document.docx"),
            document(tr("Microsoft Excel Worksheet"), "New Microsoft Excel Worksheet.xlsx"),
            .sep(),
        ]
        let own = templates.map { url in
            MenuEntry(title: url.deletingPathExtension().lastPathComponent, icon: .document) { ex.newFile(from: url) }
        }
        if !own.isEmpty { entries += own + [.sep()] }
        entries.append(MenuEntry(title: tr("Open the Templates folder"), icon: .folderOutline) {
            try? FileManager.default.createDirectory(at: templatesFolder, withIntermediateDirectories: true)
            ex.go(to: templatesFolder, newTab: true)
        })
        return entries
    }

    /// The smallest file each application opens without complaint; an empty
    /// one is rejected as damaged.
    static func blank(_ ext: String) -> Data {
        switch ext.lowercased() {
        case "rtf": return Data("{\\rtf1\\ansi\\ansicpg1252\\deff0{\\fonttbl{\\f0 Helvetica;}}\\f0\\fs24 }".utf8)
        case "docx": return Data(base64Encoded: docx) ?? Data()
        case "xlsx": return Data(base64Encoded: xlsx) ?? Data()
        default: return Data()
        }
    }

    // One empty A4 page, one empty sheet: minimal Office Open XML packages.
    private static let docx =
        "UEsDBBQAAAAIAAAAIVzJTxqw6wAAAK4BAAATAAAAW0NvbnRlbnRfVHlwZXNdLnhtbH1QvU7DMBDeeQrLK4odGBBCSTrwMwJDeYCTfUks7LPlc0v79jht6YAK" +
        "4933q69b7YIXW8zsIvXyRrVSIJloHU29/Fi/NPdScAGy4CNhL/fIcjVcdet9QhZVTNzLuZT0oDWbGQOwigmpImPMAUo986QTmE+YUN+27Z02kQpSacriIYfu" +
        "CUfY+CKed/V9LJLRsxSPR+KS1UtIyTsDpeJ6S/ZXSnNKUFV54PDsEl9XgtQXExbk74CT7q0uk51F8Q65vEKoLP0Vs9U2mk2oSvW/zYWecRydwbN+cUs5GmSu" +
        "kwevzkgARz/99WHu4RtQSwMEFAAAAAgAAAAhXLmBRHGwAAAAKgEAAAsAAABfcmVscy8ucmVsc43POw7CMAwG4J1TRN5pWgaEUJMuCKkrKgeIEjeNaB5KwqO3" +
        "JwMDIAZG278/y233sDO5YUzGOwZNVQNBJ70yTjM4D8f1DkjKwikxe4cMFkzQ8VV7wlnkspMmExIpiEsMppzDntIkJ7QiVT6gK5PRRytyKaOmQciL0Eg3db2l" +
        "8d0A/mGSXjGIvWqADEvAf2w/jkbiwcurRZd/nPhKFFlEjZnB3UdF1atdFRYob+nHi/wJUEsDBBQAAAAIAAAAIVxTE68U4gAAAFQBAAARAAAAd29yZC9kb2N1" +
        "bWVudC54bWxNkM1OwzAMx+88ReU7S8qmrlRrd9sNCQl4gCxxP6QmjhJvZTw9yRDqLrZ//vpbPhy/7VxcMcSJXAvlRkKBTpOZ3NDC1+fpuYYisnJGzeSwhRtG" +
        "OHZPh6UxpC8WHRdpg4vN0sLI7Bshoh7Rqrghjy7VegpWccIwiIWC8YE0xpgE7CxepKyEVZODLq08k7ll70W2ETW/hzsPHz/FkiXK8lVWkOIxxVW9rUH8Nbyp" +
        "kLJMPuV35T63hGkYOY9sdxnPxEx25Rn7h+qIymBoYS/rjD0RP+Bw4TvKLCfW08T/zWL9R/cLUEsBAhQDFAAAAAgAAAAhXMlPGrDrAAAArgEAABMAAAAAAAAA" +
        "AAAAAIABAAAAAFtDb250ZW50X1R5cGVzXS54bWxQSwECFAMUAAAACAAAACFcuYFEcbAAAAAqAQAACwAAAAAAAAAAAAAAgAEcAQAAX3JlbHMvLnJlbHNQSwEC" +
        "FAMUAAAACAAAACFcUxOvFOIAAABUAQAAEQAAAAAAAAAAAAAAgAH1AQAAd29yZC9kb2N1bWVudC54bWxQSwUGAAAAAAMAAwC5AAAABgMAAAAA"
    private static let xlsx =
        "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"
}
