import SwiftUI
import AppKit

// MARK: - Windows 11 toggle switch

struct WinToggle: View {
    @Binding var isOn: Bool
    @State private var hovering = false

    var body: some View {
        Capsule()
            .fill(isOn ? Win.accent : Win.controlFill)
            .overlay(Capsule().stroke(isOn ? .clear : Win.strokeStrong, lineWidth: 1))
            .frame(width: 40, height: 20)
            .overlay(alignment: isOn ? .trailing : .leading) {
                Circle()
                    .fill(isOn ? Win.textOnAccent : Win.textSecondary)
                    .frame(width: hovering ? 14 : 12, height: hovering ? 14 : 12)
                    .padding(.horizontal, 4)
            }
            .contentShape(Capsule())
            .onHover { hovering = $0 }
            .onTapGesture { withAnimation(.easeOut(duration: 0.12)) { isOn.toggle() } }
    }
}

struct SettingsRow<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    var icon: Icon? = nil
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 12) {
            if let icon { Glyph(icon: icon, size: 16, color: Win.textSecondary, weight: 1.15) }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(Win.body(12)).foregroundStyle(Win.text)
                if let subtitle {
                    Text(subtitle).font(Win.body(11)).foregroundStyle(Win.textTertiary)
                }
            }
            Spacer(minLength: 12)
            trailing()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(WinRR(radius: 5).fill(Win.controlFill.opacity(0.5)))
    }
}

// MARK: - Settings

struct SettingsDialog: View {
    @ObservedObject var ex: Explorer
    @ObservedObject var settings = Settings.shared
    @ObservedObject var prefs = Prefs.shared
    var maxHeight: CGFloat = 400
    let onClose: () -> Void

    /// Lets the snapshot helper open a specific tab.
    static var initialTab = 0
    static let aboutTabIndex = 5
    @State private var tab = SettingsDialog.initialTab
    @State private var capturing: Command?
    @State private var conflictNote: String?

    private let tabs = ["Appearance", "Shortcuts", "Quick access", "Folder icons", "Commands", "About"]

    var body: some View {
        WinDialog(title: tr("File Explorer Settings"), width: 560, onClose: onClose) {
            VStack(spacing: 0) {
                HStack(spacing: 18) {
                    ForEach(Array(tabs.enumerated()), id: \.offset) { i, name in
                        VStack(spacing: 4) {
                            Text(tr(name))
                                .font(Win.body(12))
                                .foregroundStyle(tab == i ? Win.text : Win.textSecondary)
                            Capsule().fill(tab == i ? Win.accent : .clear).frame(height: 2)
                        }
                        .fixedSize()
                        .contentShape(Rectangle())
                        .onTapGesture { tab = i; endCapture() }
                    }
                    Spacer()
                }
                .padding(.horizontal, 18)
                .padding(.top, 4)

                Divider().overlay(Win.divider)

                ScrollView {
                    Group {
                        switch tab {
                        case 0: appearance
                        case 1: shortcuts
                        case 2: quickAccess
                        case 3: folderIcons
                        case 4: CustomCommandsSettings()
                        default: about
                        }
                    }
                    .padding(18)
                }
                .frame(height: min(400, maxHeight))
            }
        } footer: {
            WinDialogButton(title: tr("Done"), primary: true, action: onClose)
        }
        // Closing the dialog by any path must disarm the global key monitor;
        // a stale `pending` swallows the user's next keystroke anywhere in
        // the app and silently rebinds the command they abandoned.
        .onDisappear { KeyCapture.shared.pending = nil }
    }

    /// Leaves shortcut capture mode, also disarming the global monitor.
    private func endCapture() {
        capturing = nil
        KeyCapture.shared.pending = nil
    }

    // MARK: Appearance

    private func languageRow(_ code: String, title: String, subtitle: String? = nil) -> some View {
        SettingsRow(title: title, subtitle: subtitle) {
            RadioDot(selected: settings.language == code)
        }
        .contentShape(Rectangle())
        .onTapGesture { settings.language = code }
    }

    @State private var isFileViewer = FileViewer.isDefault

    private var appearance: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(tr("Theme")).font(Win.body(12, weight: .semibold)).foregroundStyle(Win.text)
            ForEach(ThemeMode.allCases, id: \.self) { mode in
                SettingsRow(title: mode.label) {
                    RadioDot(selected: settings.theme == mode)
                }
                .contentShape(Rectangle())
                .onTapGesture { settings.theme = mode }
            }

            Text(tr("Language")).font(Win.body(12, weight: .semibold))
                .foregroundStyle(Win.text).padding(.top, 14)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())],
                      alignment: .leading, spacing: 6) {
                languageRow(L10n.system, title: tr("Use system language"),
                            subtitle: L10n.languages.first { $0.code == L10n.code }?.name)
                ForEach(L10n.languages) { language in
                    languageRow(language.code, title: language.name)
                }
            }

            Text(tr("Accent colour")).font(Win.body(12, weight: .semibold))
                .foregroundStyle(Win.text).padding(.top, 10)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 10)], spacing: 10) {
                ForEach(Settings.accents) { option in
                    let color = Win.isDark ? Color(hex: option.dark) : Color(hex: option.light)
                    Circle()
                        .fill(color)
                        .frame(width: 34, height: 34)
                        .overlay {
                            if settings.accentID == option.id {
                                Circle().stroke(Win.text, lineWidth: 2).padding(-3)
                                Glyph(icon: .checkmark, size: 14, color: Win.textOnAccent, weight: 1.7)
                            }
                        }
                        .contentShape(Circle())
                        .onTapGesture { settings.accentID = option.id }
                        .help(option.name)
                }
            }
            .padding(.horizontal, 2)

            Text(tr("Layout")).font(Win.body(12, weight: .semibold))
                .foregroundStyle(Win.text).padding(.top, 14)
            SettingsRow(title: tr("Compact view"), subtitle: tr("Tighter row spacing in Details view")) {
                WinToggle(isOn: $prefs.compactMode)
            }
            SettingsRow(title: tr("Navigation pane")) { WinToggle(isOn: $prefs.showNavPane) }
            SettingsRow(title: tr("Details pane")) { WinToggle(isOn: $prefs.showDetailsPane) }
            SettingsRow(title: tr("Preview pane")) { WinToggle(isOn: $prefs.showPreviewPane) }
            SettingsRow(title: tr("Remember each folder's view"),
                        subtitle: tr("Off, every folder shows the same view and sort order")) {
                WinToggle(isOn: Binding(get: { prefs.rememberViews },
                                        set: { on in if !on { FolderViews.applyToAll(ex.layout) }; prefs.rememberViews = on }))
            }
            SettingsRow(title: tr("Reopen windows and tabs at startup")) { WinToggle(isOn: $prefs.restoreSession) }
            SettingsRow(title: tr("Item check boxes")) { WinToggle(isOn: $prefs.itemCheckBoxes) }
            SettingsRow(title: tr("File name extensions")) { WinToggle(isOn: $prefs.showExtensions) }
            SettingsRow(title: tr("Hidden items")) {
                WinToggle(isOn: Binding(get: { prefs.showHidden },
                                        set: { prefs.showHidden = $0; ex.refresh() }))
            }

            Text("macOS").font(Win.body(12, weight: .semibold))
                .foregroundStyle(Win.text).padding(.top, 14)
            SettingsRow(title: tr("Default file manager"),
                        subtitle: tr("Folders and “Show in Finder” from other apps open here")) {
                WinToggle(isOn: Binding(get: { isFileViewer },
                                        set: { FileViewer.setDefault($0); isFileViewer = $0 }))
            }
        }
    }

    // MARK: Shortcuts

    private var shortcuts: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(tr("Click a shortcut, then press the keys you want."))
                    .font(Win.body(11)).foregroundStyle(Win.textTertiary)
                Spacer()
                WinButton(padding: 10, height: 26) {
                    settings.resetAllChords(); endCapture()
                } content: {
                    Text(tr("Restore defaults")).font(Win.body(11)).foregroundStyle(Win.text)
                }
                .overlay(WinRR(radius: 4).stroke(Win.stroke, lineWidth: 1))
            }
            if let note = conflictNote {
                Text(note).font(Win.body(11)).foregroundStyle(Win.accent)
            }

            ForEach(Command.groups, id: \.self) { group in
                let commands = Command.allCases.filter { $0.group == group }
                if !commands.isEmpty {
                    Text(tr(group)).font(Win.body(12, weight: .semibold))
                        .foregroundStyle(Win.text).padding(.top, 10)
                    ForEach(commands, id: \.self) { command in
                        SettingsRow(title: command.title,
                                    subtitle: settings.chords(for: command).count > 1
                                        ? tr("Also:") + " " + settings.chords(for: command).dropFirst()
                                            .map(\.display).joined(separator: ", ")
                                        : nil) {
                            HStack(spacing: 6) {
                                ShortcutChip(text: capturing == command
                                                ? tr("Press a key…")
                                                : (settings.display(for: command) ?? tr("None")),
                                             active: capturing == command) {
                                    beginCapture(command)
                                }
                                if settings.bindings[command.rawValue] != nil {
                                    WinButton(tooltip: tr("Restore default"), padding: 5, height: 26) {
                                        settings.resetChords(for: command)
                                    } content: {
                                        Glyph(icon: .undo, size: 13, color: Win.textSecondary, weight: 1.2)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func beginCapture(_ command: Command) {
        capturing = command
        conflictNote = nil
        KeyCapture.shared.pending = { chord in
            if let other = settings.conflict(for: chord, excluding: command) {
                conflictNote = tr("%1$@ was used by “%2$@”, so it has been reassigned.", chord.display, other.title)
            }
            settings.setChord(chord, for: command)
            capturing = nil
        }
    }

    // MARK: Quick access

    private var quickAccess: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(tr("Pinned folders")).font(Win.body(12, weight: .semibold)).foregroundStyle(Win.text)
                Spacer()
                WinButton(padding: 10, height: 26) { addFolder() } content: {
                    HStack(spacing: 6) {
                        Glyph(icon: .plus, size: 11, color: Win.text, weight: 1.4)
                        Text(tr("Add folder…")).font(Win.body(11)).foregroundStyle(Win.text)
                    }
                }
                .overlay(WinRR(radius: 4).stroke(Win.stroke, lineWidth: 1))
            }

            ForEach(Places.quickAccess) { place in
                SettingsRow(title: place.title,
                            subtitle: place.url?.path,
                            icon: place.icon) {
                    WinButton(tooltip: tr("Unpin"), padding: 6, height: 26) {
                        if let u = place.url { settings.unpin(u) }
                    } content: {
                        Glyph(icon: .unpin, size: 14, color: Win.textSecondary, weight: 1.2)
                    }
                }
            }

            let hidden = Array(settings.hiddenPlaces)
            if !hidden.isEmpty {
                Text(tr("Unpinned")).font(Win.body(12, weight: .semibold))
                    .foregroundStyle(Win.text).padding(.top, 12)
                ForEach(hidden, id: \.self) { path in
                    SettingsRow(title: Places.displayName(for: Mounts.url(path)),
                                subtitle: path, icon: .folderOutline) {
                        WinButton(tooltip: tr("Pin again"), padding: 6, height: 26) {
                            settings.hiddenPlaces.remove(path)
                        } content: {
                            Glyph(icon: .pin, size: 14, color: Win.textSecondary, weight: 1.2)
                        }
                    }
                }
            }
        }
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = tr("Pin")
        panel.begin { response in
            guard response == .OK else { return }
            for url in panel.urls { settings.pin(url) }
        }
    }

    // MARK: Folder icons

    private var folderIcons: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(tr("Right-click any folder and choose “Change icon” to customise it."))
                .font(Win.body(11)).foregroundStyle(Win.textTertiary)

            if settings.folderStyles.isEmpty {
                Text(tr("No customised folders yet."))
                    .font(Win.body(12)).foregroundStyle(Win.textSecondary)
                    .padding(.top, 12)
            } else {
                ForEach(settings.folderStyles.keys.sorted(), id: \.self) { path in
                    let style = settings.folderStyles[path]!
                    HStack(spacing: 12) {
                        CustomFolderIcon(style: style, size: 28)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(Places.displayName(for: Mounts.url(path)))
                                .font(Win.body(12)).foregroundStyle(Win.text)
                            Text(path).font(Win.body(11)).foregroundStyle(Win.textTertiary).lineLimit(1)
                        }
                        Spacer(minLength: 12)
                        WinButton(tooltip: tr("Reset to the default folder icon"), padding: 6, height: 26) {
                            settings.setStyle(nil, for: Mounts.url(path))
                        } content: {
                            Glyph(icon: .undo, size: 14, color: Win.textSecondary, weight: 1.2)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(WinRR(radius: 5).fill(Win.controlFill.opacity(0.5)))
                }
            }
        }
    }
}

extension SettingsDialog {

    // MARK: About

    var about: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 16) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 3) {
                    Text("File Explorer")
                        .font(Win.body(16, weight: .semibold)).foregroundStyle(Win.text)
                    Text(tr("Version %@", Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"))
                        .font(Win.body(12)).foregroundStyle(Win.textSecondary)
                    Text(tr("The Windows 11 File Explorer, rebuilt natively for macOS."))
                        .font(Win.body(12)).foregroundStyle(Win.textSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.bottom, 18)

            Divider().overlay(Win.divider)

            VStack(alignment: .leading, spacing: 10) {
                Text(tr("Created by %@", "AlexTech"))
                    .font(Win.body(13, weight: .semibold))
                    .foregroundStyle(Win.text)
                LinkRow(title: "info@alextech.ai",
                        subtitle: tr("Email"),
                        icon: .people,
                        url: "mailto:info@alextech.ai")
                LinkRow(title: "www.alextech.ai",
                        subtitle: tr("Website"),
                        icon: .link,
                        url: "https://www.alextech.ai/")
                LinkRow(title: "github.com/Swallow74/file-explorer-mac",
                        subtitle: tr("Source code"),
                        icon: .code,
                        url: "https://github.com/Swallow74/file-explorer-mac")
                // Apache 2.0 NOTICE: the original author keeps a credit.
                Text(tr("Based on the original work by %@ (Apache License 2.0).", "Alex Degryse"))
                    .font(Win.body(10)).foregroundStyle(Win.textTertiary)
            }
            .padding(.vertical, 18)

            Divider().overlay(Win.divider)

            VStack(alignment: .leading, spacing: 8) {
                Text(tr("Colophon")).font(Win.body(12, weight: .semibold)).foregroundStyle(Win.text)
                Text("""
                     Written in Swift with AppKit and SwiftUI. The Fluent icons are \
                     redrawn as vector geometry on Windows' own 16pt design grid, \
                     because the Segoe Fluent Icons font isn't available on macOS. \
                     Licensed under Apache 2.0: redistribute it freely, but keep the \
                     credit with it. Not affiliated with Microsoft.
                     """)
                    .font(Win.body(11))
                    .foregroundStyle(Win.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 18)
        }
    }
}

struct LinkRow: View {
    let title: String
    let subtitle: String
    let icon: Icon
    let url: String
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 12) {
            Glyph(icon: icon, size: 16, color: Win.accent, weight: 1.2)
            VStack(alignment: .leading, spacing: 1) {
                Text(subtitle).font(Win.body(12)).foregroundStyle(Win.text)
                Text(title)
                    .font(Win.body(11))
                    .foregroundStyle(Win.accent)
                    .underline(hovering)
            }
            Spacer(minLength: 12)
            Glyph(icon: .openWith, size: 14, color: Win.textSecondary, weight: 1.15)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(WinRR(radius: 5).fill(hovering ? Win.subtleHover : Win.controlFill.opacity(0.5)))
        .contentShape(Rectangle())
        .onHover { hovering = $0; if $0 { NSCursor.pointingHand.push() } else { NSCursor.pop() } }
        .onTapGesture {
            if let u = URL(string: url) { NSWorkspace.shared.open(u) }
        }
    }
}

struct RadioDot: View {
    let selected: Bool
    var body: some View {
        Circle()
            .stroke(selected ? Win.accent : Win.strokeStrong, lineWidth: selected ? 5 : 1.4)
            .frame(width: 18, height: 18)
            .overlay { if selected { Circle().fill(Win.textOnAccent).frame(width: 7, height: 7) } }
    }
}

struct ShortcutChip: View {
    let text: String
    let active: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Text(text)
            .font(Win.body(11))
            .foregroundStyle(active ? Win.accent : Win.text)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(WinRR(radius: 4).fill(hovering ? Win.fieldHover : Win.field))
            .overlay(WinRR(radius: 4).stroke(active ? Win.accent : Win.stroke, lineWidth: 1))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onTapGesture(perform: action)
    }
}

// MARK: - Folder icon picker

struct CustomFolderIcon: View {
    let style: FolderStyle
    var size: CGFloat = 16

    var body: some View {
        if let icon = style.iconCase {
            Glyph(icon: icon, size: size, color: style.color ?? Color(hex: FolderStyle.defaultTint),
                  weight: 1.25, twoTone: false)
        } else if let color = style.color {
            TintedFolderIcon(size: size, color: color)
        } else {
            FolderIcon(size: size)
        }
    }
}

struct TintedFolderIcon: View {
    var size: CGFloat = 16
    var color: Color

    var body: some View {
        Canvas { ctx, sz in
            let w = sz.width, h = sz.height
            let r = w * 0.085
            var tab = Path()
            let tabTop = h * 0.115, tabBottom = h * 0.46
            tab.move(to: CGPoint(x: 0, y: tabTop + r))
            tab.addQuadCurve(to: CGPoint(x: r, y: tabTop), control: CGPoint(x: 0, y: tabTop))
            tab.addLine(to: CGPoint(x: w * 0.355, y: tabTop))
            tab.addLine(to: CGPoint(x: w * 0.475, y: h * 0.245))
            tab.addLine(to: CGPoint(x: w, y: h * 0.245))
            tab.addLine(to: CGPoint(x: w, y: tabBottom))
            tab.addLine(to: CGPoint(x: 0, y: tabBottom))
            tab.closeSubpath()
            ctx.fill(tab, with: .color(color.opacity(0.75)))

            let bodyTop = h * 0.245
            let body = Path(roundedRect: CGRect(x: 0, y: bodyTop, width: w, height: h - bodyTop - h * 0.09),
                            cornerRadius: r, style: .continuous)
            ctx.fill(body, with: .linearGradient(
                Gradient(colors: [color.opacity(0.95), color]),
                startPoint: CGPoint(x: w * 0.2, y: bodyTop), endPoint: CGPoint(x: w * 0.9, y: h)))
        }
        .frame(width: size, height: size)
    }
}

struct FolderIconDialog: View {
    let item: FileItem
    @ObservedObject var settings = Settings.shared
    let onClose: () -> Void

    @State private var style: FolderStyle = FolderStyle()

    private let choices: [Icon] = [
        .folderOutline, .home, .desktop, .download, .document, .picture, .music, .video,
        .gallery, .cloud, .star, .pin, .clock, .people, .shield, .terminal,
        .network, .thisPC, .drive, .compress, .link, .eye, .settings, .recycleBin,
    ]

    private let palette: [String] = [
        "FFCE44", FolderStyle.defaultTint, "5FD9CF", "6CCB5F", "FFB556", "FF8A80",
        "FF9DC4", "C9A2FF", "9AA5B1", "FFFFFF",
    ]

    var body: some View {
        WinDialog(title: tr("Change icon: %@", item.displayName), width: 440, onClose: onClose) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 16) {
                    CustomFolderIcon(style: style, size: 48)
                    Text(item.displayName).font(Win.body(13)).foregroundStyle(Win.text)
                    Spacer()
                }

                Text(tr("Icon")).font(Win.body(12, weight: .semibold)).foregroundStyle(Win.text)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 42), spacing: 6)], spacing: 6) {
                    IconChoice(selected: style.icon == "folder") {
                        FolderIcon(size: 22)
                    } action: { style.icon = "folder" }

                    ForEach(choices, id: \.self) { icon in
                        IconChoice(selected: style.icon == icon.rawValue) {
                            Glyph(icon: icon, size: 20,
                                  color: style.color ?? Win.text, weight: 1.2, twoTone: false)
                        } action: { style.icon = icon.rawValue }
                    }
                }

                Text(tr("Colour")).font(Win.body(12, weight: .semibold)).foregroundStyle(Win.text)
                HStack(spacing: 8) {
                    ForEach(palette, id: \.self) { hex in
                        Circle()
                            .fill(Color(hex: hex))
                            .frame(width: 26, height: 26)
                            .overlay {
                                if style.tint == hex { Circle().stroke(Win.text, lineWidth: 2).padding(-3) }
                            }
                            .contentShape(Circle())
                            .onTapGesture { style.tint = hex }
                    }
                    Circle()
                        .fill(Win.controlFill)
                        .overlay(Circle().stroke(Win.strokeStrong, lineWidth: 1))
                        .frame(width: 26, height: 26)
                        .overlay { Glyph(icon: .close, size: 10, color: Win.textSecondary, weight: 1.3) }
                        .contentShape(Circle())
                        .onTapGesture { style.tint = "" }
                        .help(tr("No tint"))
                }
            }
            .padding(20)
        } footer: {
            WinDialogButton(title: tr("Reset")) {
                settings.setStyle(nil, for: item.url); onClose()
            }
            WinDialogButton(title: tr("OK"), primary: true) {
                settings.setStyle(style, for: item.url); onClose()
            }
        }
        .onAppear { style = settings.style(for: item.url) ?? FolderStyle() }
    }
}

struct IconChoice<Content: View>: View {
    let selected: Bool
    @ViewBuilder var content: () -> Content
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        content()
            .frame(width: 38, height: 38)
            .background(WinRR(radius: 5).fill(selected ? Win.selected : (hovering ? Win.subtleHover : .clear)))
            .overlay(WinRR(radius: 5).stroke(selected ? Win.accent : .clear, lineWidth: 1.5))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onTapGesture(perform: action)
    }
}
