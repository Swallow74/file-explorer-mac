import SwiftUI
import AppKit

/// Owner, access rights, and the Hidden and Locked flags of one item.
struct PermissionsView: View {
    let item: FileItem
    @State private var mode: mode_t = 0
    @State private var owner = ""
    @State private var group = ""
    @State private var hidden = false
    @State private var locked = false
    @State private var note = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            DialogRow(tr("Owner:"), owner)
            DialogRow(tr("Group:"), group)
            Divider().overlay(Win.divider).padding(.vertical, 6)
            Grid(alignment: .leading, horizontalSpacing: 26, verticalSpacing: 8) {
                GridRow {
                    Text("")
                    ForEach([tr("Read"), tr("Write"), item.isDirectory ? tr("Open") : tr("Run")], id: \.self) {
                        Text($0).font(Win.body(11)).foregroundStyle(Win.textTertiary)
                    }
                }
                ForEach(Array([tr("Owner"), tr("Group"), tr("Everyone")].enumerated()), id: \.offset) { who, name in
                    GridRow {
                        Text(name).font(Win.body(12)).foregroundStyle(Win.text)
                        ForEach(0..<3, id: \.self) { right in
                            let bit = mode_t(0o400) >> mode_t(who * 3 + right)
                            WinCheckbox(checked: mode & bit != 0) { set(mode ^ bit) }
                        }
                    }
                }
            }
            Text(FileItem.permissionsText(mode) + "  (" + String(mode & 0o777, radix: 8) + ")")
                .font(.system(size: 11, design: .monospaced)).foregroundStyle(Win.textTertiary)
            if item.isDirectory && !item.isSymlink {
                WinDialogButton(title: tr("Apply to everything inside"), action: applyInside)
            }
            Divider().overlay(Win.divider).padding(.vertical, 6)
            HStack(spacing: 24) {
                flag(tr("Hidden"), $hidden) { v in v.isHidden = hidden }
                flag(tr("Locked"), $locked) { v in v.isUserImmutable = locked }
            }
            if !note.isEmpty {
                Text(note).font(Win.body(11)).foregroundStyle(Win.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 18).padding(.top, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear(perform: load)
    }

    private func flag(_ title: String, _ value: Binding<Bool>, apply: @escaping (inout URLResourceValues) -> Void) -> some View {
        HStack(spacing: 8) {
            WinCheckbox(checked: value.wrappedValue) {
                value.wrappedValue.toggle()
                var v = URLResourceValues(), url = item.url
                apply(&v)
                do { try url.setResourceValues(v); note = "" } catch { note = error.localizedDescription }
                load()
            }
            Text(title).font(Win.body(12)).foregroundStyle(Win.text)
        }
    }

    private func load() {
        let a = try? FileManager.default.attributesOfItem(atPath: item.url.path)
        mode = mode_t((a?[.posixPermissions] as? Int) ?? 0)
        owner = a?[.ownerAccountName] as? String ?? "—"
        group = a?[.groupOwnerAccountName] as? String ?? "—"
        // Not the item's own URL: that one answers from its cache.
        let v = try? URL(fileURLWithPath: item.url.path).resourceValues(forKeys: [.isHiddenKey, .isUserImmutableKey])
        hidden = v?.isHidden ?? false
        locked = v?.isUserImmutable ?? false
    }

    private func set(_ next: mode_t) {
        if chmod(item.url.path, next) == 0 { note = "" }
        else { note = Transfers.posix(errno).localizedDescription }
        load()
    }

    private func applyInside() {
        note = tr("Applying…")
        let root = item.url, wanted = mode
        DispatchQueue.global(qos: .userInitiated).async {
            let failed = Permissions.apply(wanted, inside: root)
            DispatchQueue.main.async {
                note = failed == 0 ? tr("Done") : trp(failed, "%@ item could not be changed.", "%@ items could not be changed.")
            }
        }
    }
}

enum Permissions {
    /// Gives everything below `root` its rights. Files keep their own "run"
    /// bits: a folder's mean "may be opened", and would make every document
    /// executable. Links are left alone. Returns how many items refused.
    static func apply(_ mode: mode_t, inside root: URL) -> Int {
        var failed = 0
        let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: [],
                                                    errorHandler: { _, _ in failed += 1; return true })
        while let url = walker?.nextObject() as? URL {
            var info = stat()
            guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT != S_IFLNK else { continue }
            let folder = info.st_mode & S_IFMT == S_IFDIR
            let next = folder ? mode & 0o777 : (mode & 0o666) | (info.st_mode & 0o111)
            if chmod(url.path, next) != 0 { failed += 1 }
        }
        return failed
    }
}
