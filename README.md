<div align="center">

<img src="Resources/AppIcon.png" width="112" alt="File Explorer icon">

# File Explorer for Mac

**The Windows 11 File Explorer, rebuilt natively for macOS.**

Same layout, same Fluent iconography, same keyboard shortcuts, driving the real macOS filesystem.

[![Platform](https://img.shields.io/badge/platform-macOS%2014%2B-000000?style=flat-square&logo=apple)](https://www.apple.com/macos/)
[![Swift](https://img.shields.io/badge/Swift-6-F05138?style=flat-square&logo=swift&logoColor=white)](https://swift.org)
[![Dependencies](https://img.shields.io/badge/dependencies-none-4CC2FF?style=flat-square)](#build)
[![Tests](https://img.shields.io/badge/tests-305%20passing-6CCB5F?style=flat-square)](#tests)
[![Build](https://github.com/Swallow74/file-explorer-mac/actions/workflows/release.yml/badge.svg)](https://github.com/Swallow74/file-explorer-mac/actions/workflows/release.yml)
[![License](https://img.shields.io/badge/license-Apache%202.0-lightgrey?style=flat-square)](LICENSE)

<img src="docs/demo.gif" width="900" alt="Browsing folders, switching view modes, the context menu, and changing theme and accent colour">

</div>

## Why

I wanted Windows Explorer on my Mac. Not "a file manager with Windows-ish styling", but the actual thing: the tab strip, the command bar, the breadcrumb address bar, `Ctrl+C` / `Ctrl+V` / `F2` / `Alt+Left`, and the Fluent icons.

So I built it. No Electron, no dependencies, no package manager. One `swiftc` invocation produces a 5 MB native app.

## Highlights

|  |  |
|---|---|
| **Pixel-faithful chrome** | Tab strip with Windows caption buttons drawn where the traffic lights normally go, breadcrumb address bar with sibling drop-downs (right-click it to copy the folder's path), command bar, status bar (with a centred, azure AlexTech.ai link). Colours come from the WinUI 3 dark and light palettes. |
| **Redrawn Fluent icons** | Segoe Fluent Icons isn't licensed onto macOS, so every glyph is redrawn as vector geometry on Windows' own 16pt design grid, including the two-tone accent treatment on cut, copy, paste, rename, share, sort and view. |
| **Real Windows shortcuts** | Bound to both `Ctrl` (Windows) and `Cmd` (Mac reflex), and every one of them re-mappable from Settings. |
| **Nine view modes** | Icon grids with live thumbnails (images decoded by content, so a JPEG renamed `.webp` still shows; WebP, AVIF, HEIC, EXR, RAW, PDF, video, audio cover art, documents, text, code and fonts), List that flows into columns, Details with sortable resizable columns (folders first, except when sorting by date, which orders folders and files together), Tiles, Content, and Miller **Columns** as in the Finder. Each folder remembers its own view, sorting and grouping. **Group by** Name, Type, Date modified or Size, with collapsible Windows-style section headers (List, Tiles and Content ignore grouping, as Windows does). |
| **It actually does the work** | Copy, cut and move — same-volume copies are APFS clones, instant and free until modified — paste with `- Copy` naming in the same folder and the Windows "Replace or Skip Files" prompt (replace, replace if newer, skip, keep both, or decide file by file; folders merge) when the destination already has the names, eject for external drives, rename, ZIP, shortcuts, Recycle Bin and permanent delete, all with undo and redo. Drag and drop works inside the app, onto sidebar folders and Quick access tiles, and to and from Finder, with the drop target lighting up as you hover it. Rubber-band selection works from any empty space, additive with `Shift` or `Ctrl`. Clicking an already-selected name again turns it into an edit field, as in Explorer and Finder, while a double-click still opens. |
| **A Finder replacement** | One switch in Settings makes it the system file manager: folders opened from the Dock, the Terminal or other apps, and every *Show in Finder*, land here. Finder tags, the Services menu, AirDrop, Spotlight search inside file contents, package contents and a Recycle Bin that can restore and empty. See [Finder replacement](#power-tools). |
| **Network drives that never freeze it** | A NAS that is asleep or switched off costs you one tab showing a wait card, not the window: Home, the sidebar and every other folder keep working, and the listing appears by itself if the server wakes up. |
| **Your language** | The interface is translated into 16 languages (see [Languages](#languages)) and follows the macOS language by default. English is the fallback. |
| **Power tools** | Dual pane, a background transfer queue with progress, archive browsing, batch rename, folder compare and sync, a drop shelf, workspaces, network shares, SFTP, a command palette, a search language with saved searches, a live preview pane, password-protected archives, permissions, disk usage, a duplicate finder and user-defined commands. Tabs shrink to fit, drag into a new order, close with the middle button and get a right-click menu (duplicate, paste-to-tab, close, close others, close to the right), and dropping a file onto a tab sends it to that tab's folder without leaving the current one. |

<div align="center">
<img src="docs/details.png" width="440" alt="Details view"> <img src="docs/icons-view.png" width="440" alt="Large icons view with thumbnails">
<img src="docs/grouping.png" width="440" alt="Details view grouped by Date modified with collapsible headers"> <img src="docs/context-menu.png" width="440" alt="Windows 11 context menu">
<img src="docs/palette.png" width="440" alt="Command palette"> <img src="docs/light.png" width="440" alt="Light theme with a green accent">
</div>

## What's new

The most important additions of the latest releases; the full list is in [Changes in this fork](#changes-in-this-fork).

- **A switched-off NAS no longer blocks the app.** With a share still mounted and its server gone, Home, the sidebar, This PC and the launch itself used to hang for minutes. Now only the tab on that share waits, says after 30 seconds that it is not available, and recovers on its own.
- **One azure for the favourites.** The default blue places (Desktop, Pictures, Applications, This PC, cloud drives) and custom icons with no colour of their own all use the azure of the *Change icon* palette, so the default favourites match the ones you customise. Folders stay Windows' yellow.
- **SFTP.** Browse a server at `sftp://user@host/path` and copy both ways, with the keys and aliases you already use in Terminal.
- **New copy engine.** Permissions, tags, dates and links survive, folders merge, transfers pause and resume, and what fails is listed item by item with *Try again*.
- **Command palette** (`Ctrl+Shift+P`), for any command, place, recent server or folder.
- **Search with filters**: `kind:`, `ext:`, `size:`, `date:`, `tag:`, `content:`, `regex:`, and searches saved in the sidebar.
- **Miller columns, and a view for each folder**, remembered with its sorting and grouping.
- **Live preview pane** (`Alt+P`), **permissions editor**, and **archives with a password** (zip AES-256, 7z, tar).
- **Windows and tabs can come back** at the next launch (*Settings > Appearance*), and tabs can be dragged into a new order.
- **Disk usage treemap, folder sizes, flat view, duplicate finder, checksums, image conversion.**

## Download

Grab the latest build from [Releases](https://github.com/Swallow74/file-explorer-mac/releases/latest). Apple Silicon (arm64) only, macOS 14 or newer. Intel Macs are no longer supported from 1.4.17; 1.4.16 is the last universal build.

Since 1.3.1 the release is signed with a Developer ID and **notarized by Apple**: open the `.dmg` (or unzip the `.zip`, which the in-app updater uses), drag to Applications and double-click, nothing to unblock. Releases up to 1.3.0 were only ad-hoc signed; if macOS refuses one of those, use **System Settings > Privacy & Security > Open Anyway**, or clear the quarantine flag:

```bash
xattr -dr com.apple.quarantine "/Applications/File Explorer.app"
```

If you would rather not trust a download at all, build it from source. That takes one command and produces a binary macOS trusts, because it never came from the internet.

## Power tools

Everything below is optional. Turn a feature off and the app is still the Explorer clone it started as.

<div align="center">
<img src="docs/dual-pane.png" width="440" alt="Dual pane with the shelf open"> <img src="docs/archive.png" width="440" alt="Browsing inside a zip archive">
</div>

**Dual pane** (`Ctrl+U`). Two independent panes, each with its own tabs and history. `Tab` switches, `Ctrl+Shift+U` swaps them, and the overflow menu copies or moves the selection straight to the other pane. Columns drop out as a pane narrows rather than overflowing it.

**Background transfers.** Copies and moves run on a queue with a progress bar in the status bar, a rate and time estimate, and pause and cancel buttons; the Dock icon shows the progress too. Nothing blocks the window, and a move within one volume is still instant. Permissions, tags, dates, extended attributes and symbolic links are kept. Files that fail are listed one by one with *Try again*, the rest go through, and a disk without enough room is reported before the first byte.

**Command palette** (`Ctrl+Shift+P`). Type a few letters of any command, place, recent server or folder and press `Enter`.

**Search.** The box searches the folder and everything below it, showing results as they come; folders linked from directly inside it are searched too. From *Home* and *This PC* it covers every local drive. Spotlight's index answers at once, while a scan of the names on several threads finds what is not indexed: seconds for millions of files, with hidden and system folders left for last. Network shares are searched when you start from one of them (or from *Network*), files kept in the cloud are never downloaded, and a disk that stops answering ends the search instead of hanging it. Sorting and *Filter* apply to the results, even while the search is running. `content:` from *Home* and *This PC* uses the index alone. Besides plain words it understands `kind:image,video`, `ext:pdf,docx`, `size:>10mb`, `size:1mb..5mb`, `date:today`, `date:7d`, `date:2026-03`, `created:>2026`, `tag:red`, `content:"text"`, `regex:^IMG_`, wildcards (`*.jpg`), quotes and `-` to exclude. The arrow in the box offers the common filters, and *Save this search* keeps one in the sidebar.

**Preview pane** (`Alt+P`). A live Quick Look preview — pages of a PDF, playing video, scrolling text — in a resizable pane, with dimensions, camera, exposure, duration, codec and the like underneath.

**Permissions.** *Properties > Permissions* shows and changes read, write and run for owner, group and everyone, plus *Hidden* and *Locked*, on one item or on everything inside a folder.

**New.** The *New* menu creates real blank Word, Excel and RTF documents, and anything you put in the *Templates* folder.

**Creating archives.** *Add to archive…* (`Ctrl+Shift+E`) makes zip, 7z or tar (gz, xz, zst) with a choice of compression, and zip with an AES-256 password.

**Archive browsing.** Double-click a zip or a tarball and walk into it like a folder. Open a file inside and it is extracted to a scratch folder first. Extract the whole thing, or just the selection, from the command bar. Zip, 7z, the tar family (`.tar.gz`, `.tar.bz2`, `.tar.xz`, `.tar.zst`), iso, cab, cpio and lha go through the system's own `bsdtar`. RAR (including multi-volume sets: open `name.part1.rar` and the rest is found beside it; the folder is named `name`, without `.part1`), a lone `.gz`/`.bz2`/`.xz`, ARJ, ACE and StuffIt go through the bundled `unar`/`lsar` helpers; 7z and zip also fall back to them when `bsdtar` cannot read a method. Password-protected zip, RAR and 7z archives ask for the password; it is not stored.

**Batch rename** (`Ctrl+Shift+R`). Find and replace, prefix, suffix, numbering, case, extension, with a live preview and clash detection before anything is touched. It lands on the undo stack as one step.

**Select by pattern** (`Ctrl+G`). Total Commander's mask selection: `*.jpg; *.png`, `?` for one character, a bare word for "name contains". Adds to or removes from the current selection, with a live count of what matches.

**Find duplicate files.** *Tools > Find duplicate files* scans a folder tree (the current one by default) for byte-identical files: sizes first, then a hash of the first 64 KB, then a full SHA-256, so a 50 GB folder is not read twice. Groups are listed largest waste first; *Keep the oldest* or *Keep the newest* marks the rest, and *Move to Recycle Bin* sends them there with undo. It never trashes every copy of a group.

**Folder properties.** *Properties* on a folder (or a link to one) shows its total size with the file and folder count, updated live while it is being calculated; closing the dialog stops the count.

**Checksums.** *Properties > Checksums* shows MD5, SHA-1 and SHA-256 of a file, computed in one pass off the main thread, each with a copy button. Paste a published hash into *Compare with* and it tells you which one matches.

**Image conversion.** Right-click one or more images > *Convert image*: JPEG, PNG, HEIC or TIFF, or a downscale to 3840, 1920, 1280 or 640 px on the longest side keeping the format. Copies land next to the originals with their metadata and orientation, and Undo removes them.

**Folder sizes.** *View > Show > Folder sizes* fills the Size column of Details for folders too, with their recursive size, computed two at a time in the background and remembered for five minutes; sorting by size then orders folders by it. Network volumes are left blank on purpose, so a NAS is never walked just to fill a column.

**Flat view** (`Ctrl+Shift+F`). Shows every file below the current folder in one list, folders flattened away, each row naming the sub-folder it lives in. Sort, filter, select and act on them as usual; leaving the folder ends it. Capped at 50,000 files.

**Disk usage.** *Tools > Disk usage*, or right-click a folder or drive. Scans the tree (hidden files included, without crossing into other volumes) and shows a squarified treemap next to a list with share bars; click a folder in either to drill in, *Up one level* to come back, *Open in this window* to go there.

**Folder compare and sync.** Compare two trees, see what is only on one side and what differs, then copy one way — files that are newer at the destination are left alone. Defaults to the two panes when they are open.

**Shelf** (`Ctrl+Shift+S`). A staging area that survives navigation: drop files in, go somewhere else, drop them out. Or use Copy here and Move here.

**Workspaces.** Save the tabs open in each pane, the split and the view mode under a name, and restore them later.

**Network shares** (`Ctrl+K`). Connect to SMB, AFP, NFS, FTP and WebDAV, with recent servers remembered. macOS owns the sign-in, so no password is ever typed into File Explorer. The **Network** page also lists the machines found on the local network — Bonjour announcements plus a pass on the connected subnets — each opening into its shared folders; the Mac itself is never listed, and any computer can be dismissed with right-click > *Don't show on Network*. Opening a sleeping or slow server shows a "waiting for the server" card while the listing runs in the background, so the window keeps responding.

**SFTP.** Type `sftp://user@host/path` in the address bar or in *Connect to server*. It goes through the `sftp` that ships with macOS, so your keys, agent, Keychain and `~/.ssh/config` aliases work as they do in Terminal and File Explorer never reads them; when ssh needs a password or meets a new server, a small window asks. Browse, open, rename, create folders, delete, and copy both ways with paste, drag and drop or the second pane. There is no Recycle Bin on a server, so deleting is permanent and asks first; transfers are always copies; search covers the folder on screen.

**Finder replacement.** *Settings > Appearance > macOS > Default file manager* makes File Explorer the system file viewer: folders opened from the Dock, the Terminal (`open .`) or any other app land in a tab here, and every app's *Show in Finder* reveals the file here with it selected. Switching it off hands both back to the Finder. Folders dropped on the Dock icon open too. Finder **tags** show as colour dots after the name and are set from right-click > *Tags*, stored exactly as the Finder stores them. The app menu carries the system **Services** menu for the selection (Quick Actions included), the context menu sends files over **AirDrop** and opens bundles with *Show package contents*, and search adds **Spotlight** results — matches inside files, not just in names — on indexed local volumes. In the Recycle Bin, *Restore* puts back whatever File Explorer deleted and *Empty Recycle Bin* clears it.

**Commands.** Your own scripts in the context menu, with the selection in the environment (`$FE_SELECTION`, `$FE_NAMES`, `$FE_FIRST`, `$FE_DIR`, `$FE_COUNT`). Managed from Settings, stored in `~/Library/Application Support/File Explorer/commands.json`. Deliberately scripts rather than loadable native code: a plugin that can crash or compromise the app is not a feature.

## Build

Requires the Swift 6 toolchain that ships with Xcode. The Command Line Tools alone are not enough: SwiftUI's `@State` and friends expand through the `SwiftUIMacros` plugin, which only ships inside a full Xcode. No Xcode project, no Node, no Homebrew.

```bash
git clone https://github.com/Swallow74/file-explorer-mac.git
cd file-explorer-mac
./build.sh
open "build/File Explorer.app"
```

`./build.sh` produces an Apple Silicon (arm64) binary, which is what the releases ship.

After changing the source, run the gate before you commit — it builds and runs the whole test suite in about 36 seconds:

```bash
./Tools/check.sh
```

A pre-push hook runs it for you on every push to `main`. Enable it once per clone with `git config core.hooksPath .githooks`.

To keep it around:

```bash
cp -R "build/File Explorer.app" /Applications/
```

To update an installed copy after pulling new commits — the installed app does not track the build folder on its own:

```bash
git pull
./build.sh
rm -rf /Applications/"File Explorer.app"
cp -R "build/File Explorer.app" /Applications/
```

> macOS asks permission the first time the app reads Desktop, Documents, Downloads or a removable volume. Until you allow it, those folders list as empty. That is macOS, not the app.

## Keyboard shortcuts

Every shortcut works with **`Ctrl`** (as on Windows) *and* **`Cmd`** (as Mac muscle memory expects). `Alt` means `Option`.

<table>
<tr><td valign="top">

**Clipboard and files**

| Shortcut | Action |
|---|---|
| `Ctrl+C` | Copy |
| `Ctrl+X` | Cut |
| `Ctrl+V` | Paste |
| `Ctrl+Shift+V` | Paste shortcut |
| `Ctrl+Shift+C` | Copy as path |
| `Ctrl+Z` / `Ctrl+Y` | Undo, redo |
| `F2` | Rename |
| Click a selected name again | Rename in place |
| Click away while renaming | Apply the new name, like Windows |
| `Delete` | Recycle Bin |
| `Shift+Delete` | Delete permanently |
| `Ctrl+Shift+N` | New folder |
| `Ctrl+Shift+E` | Add to archive |
| `Enter` | Open |
| `Space` | Quick Look preview (`Space`/`Esc` closes) |
| `Ctrl+Space` | Toggle the item in the selection |
| `Ctrl+G` | Select by pattern |
| `Ctrl+Shift+F` | Flat view |
| `Alt+Enter` | Properties |

</td><td valign="top">

**Navigation**

| Shortcut | Action |
|---|---|
| `Alt+Left` / `Alt+Right` | Back, forward |
| `Alt+Up` | Up one level |
| `Backspace` | Back |
| `F5` / `Ctrl+R` | Refresh |
| `Ctrl+L` / `Alt+D` / `F4` | Address bar |
| `Ctrl+F` / `F3` | Search |
| `Ctrl+D` | Show desktop (Win+D) |
| `Ctrl+Shift+D` | Go to Desktop folder |
| `Ctrl+Shift+H` | Go Home |
| `Ctrl+Shift+J` | Go to Downloads |
| Type letters | Type-ahead jump |

</td><td valign="top">

**View, tabs and windows**

| Shortcut | Action |
|---|---|
| `Ctrl+Shift+1` to `9` | The nine view modes |
| `Ctrl+Shift+P` | Command palette |
| `Ctrl+Scroll` | Cycle icon sizes |
| `Ctrl+T` / `Ctrl+W` | New tab, close tab |
| `Ctrl+Shift+T` | Reopen the last closed tab |
| `Ctrl+Tab` | Next tab |
| `Ctrl+1` to `9` | Jump to tab |
| `Ctrl+N` | New window |
| `Ctrl+A` | Select all |
| `Alt+P` / `Alt+Shift+P` | Preview, details pane |
| `Ctrl+H` | Hidden items |
| `Ctrl+U` | Dual pane |
| `Tab` | Switch pane |
| `Ctrl+Shift+U` | Swap panes |
| `Ctrl+Shift+R` | Batch rename |
| `Ctrl+Shift+S` | Shelf |
| `Ctrl+K` | Connect to server |
| `Ctrl+,` | Settings |

</td></tr>
</table>

`Ctrl+D` is Windows' `Win+D`: it hides every app so the desktop itself is showing, and puts them back when you press it again.

## Settings

<img src="docs/settings.png" width="520" align="right" alt="Settings">

The gear at the right end of the command bar, also in the `...` menu, the background right-click menu, and on `Ctrl+,`.

- **Appearance.** System, Light or Dark, **language** (follow the system or pick one; it applies at once), eight accent colours, and toggles for compact view, the three panes, item check boxes, extensions and hidden items. *Remember each folder's view* (off: one view everywhere) and *Reopen windows and tabs at startup* are here too.
- **Shortcuts.** Re-map any command. Click a shortcut, press the keys. If the combination is taken it is moved off the other command and you are told which. Per-command and global reset.
- **Quick access.** Everything pinned to the sidebar: the six Windows defaults plus **Applications**, the folder macOS keeps its apps in. Unpin any of it, restore what you unpinned, add folders, and drag an entry onto another to change the order (or use *Move up* / *Move down*).
- **Folder icons.** The folders you have customised, with a reset for each.

**Pinning.** Right-click any folder, in the list or the sidebar, then choose *Pin to Quick access*.

**Custom folder icons.** Right-click a folder and choose *Change icon*, then pick a Fluent glyph and a colour, or tint the standard folder. Glyphs with no colour of their own take the azure of the palette, the same as the default blue places in the sidebar and on Home; the standard folder is yellow. It applies in the file list, the sidebar and the Home tiles.

<br clear="right">

## Languages

English, Čeština, Dansk, Deutsch, Ελληνικά, Español, Français, Italiano, Nederlands, Polski, Português, Русский, Svenska, Türkçe, Українська, 日本語 and 简体中文.

- **Default: system.** The app picks the first language in the macOS preference list that it ships with (any Chinese variant maps to Simplified Chinese). If none matches, or the list is empty, it uses English.
- **Change it** in *Settings > Appearance > Language*. The window, menus and dialogs switch immediately, with no restart. Only the standard macOS panels (open and save sheets, system alerts) follow the new language at the next launch.
- **What is not translated:** file names, your own folder names, the About credits, and the keys shown in shortcuts. Menu and file-type names that Windows itself does not localise (`ZIP`, `PowerShell`) stay as they are.
- **Developers:** `WINEXP_LANG=<code>` forces a language for one run (for example `WINEXP_LANG=ja`). The self-test and the demo always run in English.

**Adding a language.** The English text is the key, so there is no table to keep in sync.

1. Create `Resources/<code>.lproj/Localizable.strings` with one `"English text" = "translation";` line per string. Copy `it.lproj` as a starting point.
2. Keep the placeholders: `%@` in order, or `%1$@`, `%2$@` when the word order changes. Plural strings hold their forms separated by `|` (one, few, many, other, as far as the language uses them).
3. Add the language to `L10n.languages` in `Sources/L10n.swift`, and its plural rule to `L10n.pluralIndex` if it needs one.
4. Rebuild. `build.sh` copies every `*.lproj` and lists them in `CFBundleLocalizations`. A string with no translation shows in English, so partial translations are fine.

Strings are wrapped in `tr("…")` and `trp(count, "one", "other")`; stored values (sort keys, grouping, settings) stay in English and only their display label is translated.

## How the icons were made

Windows draws its command bar with **Segoe Fluent Icons**, a font that ships with Windows and isn't available on macOS. Copying the font wasn't an option, so the glyphs are reconstructed instead.

Each icon is authored as a string in a small path language, on the same 16x16 grid Fluent uses:

```swift
.paste:  ("R 3.4 3.0 9.2 10.6 1.5 M6.2 3.0 V2.4 C6.2 1.9 6.5 1.6 7 1.6 H9 C9.5 1.6 9.8 1.9 9.8 2.4 V3.0", "")
.filter: ("M2.4 3.4 H13.6 L9.2 8.6 V13.4 L6.8 11.8 V8.6 Z", "")
```

`M/L/H/V/C/Q/Z` are the usual SVG commands, `O` adds a circle, `R` a rounded rect, `K` an arc. A parser of about 60 lines turns them into SwiftUI `Path`s rendered in a `Canvas`. A second, optional layer per icon carries the accent-coloured part: the blue rings on the scissors, the blue sheet inside the clipboard. That layer is what makes the command bar read as Windows rather than as generic line art.

The palette was taken from the WinUI 3 design tokens and cross-checked by sampling pixels out of a real Windows 11 screenshot.

## Architecture

```
Sources/
  Theme.swift          WinUI 3 colour system, metrics, type ramp
  Glyphs.swift         Fluent icon set: path mini-language and renderer
  FileIcons.swift      Folder and file-type artwork, Quick Look thumbnails
  Model.swift          FileItem, Windows metadata formatting, known folders
  Explorer.swift       Tabs, history, selection, clipboard, file ops, undo, search
  QuickLook.swift      Space-bar Quick Look preview panel
  Grouping.swift       The "Group by" buckets and their Windows labels
  Settings.swift       Re-mappable shortcuts, theme, language, folder icons, pinning
  L10n.swift           Languages, system-language detection, tr() and plural forms
  WindowModel.swift    One or two panes per window
  Transfers.swift      Background queue: progress, pause, conflicts, Dock icon
  TransferRun.swift    The copy engine: clones, merges, metadata, per-item failures
  FolderViews.swift    The view, sorting and grouping each folder remembers
  ColumnsView.swift    Miller columns
  Preview.swift        Live preview pane and media details
  Permissions.swift    The Permissions tab in Properties
  Session.swift        Windows and tabs restored at startup
  MenuBar.swift        The macOS menu bar, built from the command list
  Search.swift         Search language, live results, saved searches
  Walker.swift         The multi-threaded scan of names behind the search
  Palette.swift        Command palette
  NewFiles.swift       New menu, blank documents, templates
  SFTP.swift           Browsing and transfers over the system's sftp
  Updater.swift        Update check against GitHub Releases and self-update
  MacIntegration.swift Default file viewer, Finder tags, Spotlight, Recycle Bin restore
  Archives.swift       Reading and extracting archives (bsdtar, plus the bundled unar for RAR and lone .gz)
  ArchiveJobs.swift    Creating archives, passwords, running helper tools
  BatchRename.swift    The rename rule and its dialog
  CompareSync.swift    Folder comparison and one-way sync
  Tools.swift          Select by pattern, checksums, duplicate finder, image conversion
  DiskUsage.swift      Folder sizes column, flat view, disk usage scanner and treemap
  NetworkView.swift    Bonjour and LAN host discovery, share browsing
  RemoteServers.swift  Network shares, mounted by macOS itself
  Mounts.swift         Which paths are on a share, without contacting the server
  Workspaces.swift     Saved pane and tab layouts
  Shelf.swift          The staging area
  Marquee.swift        Rubber-band selection
  CustomCommands.swift User-defined scripts in the context menu
  Controls.swift       Win11 buttons, flyout menus, AppKit-backed text fields
  Chrome.swift         Title bar, address bar, command bar
  Sidebar.swift        Navigation pane and drop handling
  FileList.swift       Details, icons, list, tiles, content, right-click routing
  HomeView.swift       Quick access and Recent
  Panes.swift          Status bar, details pane, preview pane
  Dialogs.swift        Properties, delete confirmation, errors
  SettingsDialog.swift Settings and folder-icon dialogs
  ContextMenus.swift   Right-click menus
  ContentView.swift    Root layout, flyout and dialog hosting
  App.swift            Window setup, key bindings
  main.swift           The executable's entry point
  SelfTest.swift       End-to-end checks
  SelfTestMore.swift   More of them: copy engine, search, archives, SFTP
  Demo.swift           The scripted tour behind the README animation
Resources/
  <code>.lproj/        Localizable.strings per language
Vendor/
  unar/                unar + lsar 1.10.8 (LGPL-2.1+, built for macOS 14) bundled into Contents/Helpers, with their licence
Tools/
  build-unar.sh        Rebuilds Vendor/unar from the upstream sources
  MakeIcon.swift       Draws the app icon, one render per icon-set size
  release.sh           Signs, notarizes and staples a release build
  package.sh           Zips the release with its install instructions
  dmg.sh               Signed and notarized DMG for manual installs
  check.sh             Local gate: builds and runs the self-test suite
.githooks/
  pre-push             Runs Tools/check.sh before a push to main
build.sh               Compiles and assembles the .app bundle
```

Two decisions worth calling out:

- **Right-click routing.** Context-menu targets register an invisible marker view, and a window-level monitor picks the smallest target under the pointer, falling back to the file-area background. Fighting AppKit's hit-testing instead would have swallowed the left clicks SwiftUI needs for selection and drag and drop.
- **Rubber-band selection is routed the same way.** A SwiftUI drag gesture on the list background never fires, because the enclosing ScrollView claims drags for scrolling first. A window-level monitor takes the press only when it lands on empty space inside a pane, so a drag that starts on an item still drags the item.
- **Shortcuts match on key code, not character.** `Shift+3` reports `#`, not `3`, so matching on characters silently breaks every `Ctrl+Shift+<digit>` binding.

## Tests

```bash
WINEXP_SELFTEST=1 "build/File Explorer.app/Contents/MacOS/FileExplorer"
```

Creates a scratch folder and drives the **real** key handler and file operations through copy, cut, paste, undo, rename (including the second-click rename), delete, restore, navigation, tabs, view modes, type-ahead, sorting, grouping and section folding, search, shortcut re-mapping, pinning and the Quick access order (including the payload of a sidebar drag), folder icons, right-click routing and the safety of archive extraction against crafted entry names. the language layer (every shipped language loads, keeps its placeholders and plural forms) checksums, pattern masks, the duplicate finder and image conversion, and the flat listing, the disk-usage tree and its treemap, and a throwaway local SSH server for SFTP, password-protected archives, the search language, the copy engine (merges, metadata, cancellation), and **305 checks** in all. The suite is deterministic: it never depends on the order background transfers land in.

The suite runs **locally**, before a commit reaches GitHub:

```bash
./Tools/check.sh          # build + self-test, exits non-zero on failure
```

A pre-push hook runs the same gate on every push to `main` (36 seconds, no queue, no network). It blocks the push if a check fails; `git push --no-verify` overrides it, `FE_SKIP_PREPUSH=1` skips the hook entirely. Install it once per clone with `git config core.hooksPath .githooks`.

GitHub Actions is kept for what it is uniquely good at: checking the **released artifact**. When a release is published, `.github/workflows/release.yml` compiles the source in a clean environment, runs the suite, then downloads the very zip the in-app updater serves and verifies its Developer ID signature, its notarization ticket and its staple, and runs the suite again **on the shipped binary**.

Development helpers: `WINEXP_START=<path>` opens at a folder (or an `sftp://` address, with `WINEXP_SSH` for extra ssh options), `WINEXP_LANG=<code>` forces the interface language, `WINEXP_SNAPSHOT=<file.png>` writes a screenshot of the window, `WINEXP_SIZE=1400x900` opens at a given size, `WINEXP_TEST=menu:context|dialog:settings|dialog:checksums|duplicates|pattern|disk-usage|flat|folder-sizes|dialog:about|dual|dual-home|rename|archive|compare|marquee|drop|palette|compress|columns|preview|permissions|light|conflicts|failed|password|menu:search|search:<query>` opens a particular menu, dialog or layout for inspection, and `WINEXP_DEMO=<dir>` drives the scripted tour that produces the animation at the top of this page.

## Deliberate differences

- **Extensions are shown by default.** Windows hides known ones. The toggle is in `View > Show > File name extensions`.
- **The Recycle Bin is the macOS Trash**, so deleted items land where the rest of the system expects them. *Restore* only knows the origin of items File Explorer itself deleted: the Finder keeps its own "Put Back" records private.
- **Drives.** The boot volume is labelled `Local Disk (C:)`, other locally mounted volumes appear under This PC by their own names, and network-mounted volumes appear only under Network.
- **Quick access starts with Applications too.** Windows has no `/Applications`; the Mac does, so it is pinned in the sidebar next to the six Windows defaults, with a glyph of its own.
- **The favourites can be reordered.** The Finder's sidebar list is fixed; here you drag a Quick access entry onto another one, or use *Move up* / *Move down*, and the order is remembered.
- **"Account disconnected"** reports what is actually on the Mac. It reads *iCloud Drive* or *OneDrive* when either is present, and *Account disconnected* when neither is.
- **Views are per folder**, as in Windows, but one switch in Settings makes them the same everywhere.
- **Files on a server are not local files**: no Recycle Bin, no undo and no thumbnails there, and a file opened from a server is a copy — save it and upload it to change the original.
- Archive browsing is read-only. Dropping files into a zip is not supported.
- **Undo history is per pane.** Each pane undoes its own operations; Windows keeps one history per window.
- **A dragged selection carries the item under the pointer.** Windows drags the whole selection.

## Changes in this fork

Developed and maintained by [AlexTech](https://www.alextech.ai/), starting from [gmazaratti/windows-explorer-mac](https://github.com/gmazaratti/windows-explorer-mac). Everything below was added on top of the original 1.0 code base.

**File operations**
- **New copy engine** on `copyfile(3)`: permissions, tags, dates, extended attributes and links survive, same-named folders merge, a full or unplugged disk is an error message instead of a crash, and a replaced file goes to the Recycle Bin only once its replacement is complete.
- **Pause and resume**, progress on the Dock icon, a warning before quitting with transfers running.
- **Failures item by item**, with *Try again* for just those; *Replace only if newer* and *Let me decide for each file* in the conflict dialog.
- **SFTP** browsing and transfers, through the system's own `sftp`.
- **Creating archives**: zip, 7z, tar.gz, tar.xz, tar.zst, compression level, AES-256 passwords; protected archives open with their password, and extraction has progress and cancel.
- **Permissions editor** in Properties; **blank Office documents and templates** in the *New* menu.
- **Replace or Skip Files** dialog, as in Windows: replace, skip or keep both when the destination already has the names.
- **Progress dialog** modelled on the Windows 11 copy window: percentage, live speed graph, name, time left and item count.
- **APFS clones** for same-volume copies: instant at any size, free until modified. exFAT and network mounts fall back to the byte copy.
- **Eject** for external drives and network shares, from the context menu and the sidebar.
- **Paste into a folder**: right-click a folder > *Paste* drops the clipboard files (or a cut) inside it; *Copy* on a folder copies the whole folder.
- **Delete on network shares**: volumes without a Recycle Bin (SMB/NAS) offer a permanent delete instead of failing silently.
- Quick access tiles and network hosts/shares open with a double-click, like folders (a single click used to enter).
- Cancelling a cross-volume move or a copy keeps the original and removes the partial copy (the original used to be deleted).
- Network copies: 4 MB blocks, one progress update per block, smoothed speed graph and ETA that falls back to the overall average on slow shares.
- Safer transfers: a failed cross-volume move records its orphaned copy so undo can remove it, same-volume moves advance the bar per item, cancel no longer stalls the main thread, copy collisions always get the `- Copy` suffix.
- Undo and redo are honest: per-item failures are reported, only what really reverted is redoable, undoing *New folder* restores the same items, and every tab showing a touched folder refreshes.
- **Hostile archives refused.** A zip with a member named `-P` could write outside the extraction folder; entry names are now passed to `bsdtar` after `--`, and a folder copied into itself is rejected.
- **Renaming cannot escape a folder.** Names containing `/` or equal to `.`/`..` (typed inline or produced by a batch-replace) are rejected before the move runs — previously `moveItem` resolved them and the file left the folder.
- **Sync is a one-way copy that never destroys:** files newer at the destination are left alone, the trashing of replaced files happens off the main thread, and the queueing of the copy is reported back when it lands.
- **Deletes on shares never freeze the window**: trashing or permanently removing items on SMB/NAS runs on a worker with the "waiting for server" card over the pane, exactly like a slow listing.

**Power tools**
- **Select by pattern** (`Ctrl+G`) with `*`/`?` masks, several separated by `;`.
- **Duplicate finder**: size, partial hash, full SHA-256; auto-mark keeping the oldest or newest, trash with undo, never every copy.
- **Folder totals in Properties**: running size and counts while calculating (it used to read 0 bytes until the end, and always in *Details*), links to folders included.
- **Checksums** tab in Properties (MD5, SHA-1, SHA-256) with copy buttons and a paste-to-verify field.
- **Convert image** in the context menu: JPEG/PNG/HEIC/TIFF or downscale, metadata kept, undoable.
- **Folder sizes** in the Details Size column (recursive, background, local volumes only), used when sorting by size.
- **Flat view** (`Ctrl+Shift+F`): every file under the folder in one list, with its sub-folder shown.
- **Disk usage** analyser: treemap plus share list, drill-down, no volume crossing.
- Dialog buttons size to their label, so long translations no longer wrap.

**macOS integration**
- **Thumbnails for far more formats**: images are decoded by content through ImageIO (a JPEG saved as `.webp` used to show only a generic icon, because Quick Look trusts the extension), with Quick Look as the fallback and the route for documents, text, code, audio, fonts and the rest; files nothing can draw are asked once, not on every redraw.
- **Default file manager** switch: takes over folder opening and *Show in Finder* requests system-wide (`NSFileViewer` plus the `public.folder` handler), and gives them back when turned off.
- **Finder tags**: colour dots in Details and icon views, a *Tags* submenu to set them; skipped on network volumes to keep listings fast.
- **Services menu**, **AirDrop**, *Show package contents*, **Spotlight** content search, Recycle Bin *Restore* and *Empty Recycle Bin*.

**Navigation and views**
- **Columns view**, a view remembered per folder, more Details columns (created, tags, permissions…) chosen from the header menu and sized to fit with a double-click.
- **Search language** with filters, regular expressions and content search, live results and saved searches in the sidebar.
- **Search across drives**: from *Home* and *This PC* the search box covers every local drive instead of the home folder alone, follows linked folders, and shows Spotlight's matches at once. Before, a share mounted in the home folder could keep the scan busy for so long that nothing ever came up.
- **Fast search**: names are read on several threads and only the files that fit are looked at in full, so searching a whole Mac takes seconds instead of minutes. The order and the *Filter* chosen while a search runs now hold, and refreshing, deleting or renaming keeps the results on screen instead of going back to the folder's own listing.
- **Command palette**, a complete macOS menu bar, windows and tabs reopened at startup.
- **Preview pane** with live Quick Look and media details; free space in the status bar.
- **Tabs** shrink, reorder by dragging and close with the middle button; middle-clicking a folder opens it in a new tab.
- A folder you may not open says so, with a button to the Privacy settings, instead of looking empty.
- **Keyboard never stuck in a text field**: a click on the listing (or anywhere outside the field) ends editing in the address bar, the search box or an inline rename, as Windows does. Before, the field kept the keyboard, so Space typed into the search instead of opening Quick Look and `Cmd+Backspace` erased text instead of deleting the file.
- **Address bar right-click**: right-clicking the breadcrumb bar opens a *Copy path* menu that puts the current folder's path on the clipboard.
- **Nav bar matches Windows 11**: a `⌄` history button between forward and up opens the tab's whole navigation history with the current page checked, and Refresh now sits after the address bar (before the search box) instead of beside the arrows.
- **RAR and more archive formats**: RAR (multi-volume sets included), 7z, iso, cab, cpio, lha, ARJ, ACE, StuffIt and a lone `.gz`/`.bz2`/`.xz` open like folders and extract from the command bar, the context menu and a double-click. RAR and the lone compressors use `unar`/`lsar`, bundled in `Contents/Helpers` as separate programs (LGPL-2.1+; licence in `NOTICE` and `Resources/unar-LICENSE.txt`).
- **Sidebar favourites**: drag a folder onto the navigation pane (not onto a row) to pin it, as in the Finder; right-click > *Unpin from Quick access* removes it; the sidebar updates at once.
- **Applications in the favourites**: `/Applications` is pinned by default after the six Windows defaults, with its own app-grid glyph in the sidebar, in the Home tiles, in the tab and in the breadcrumb. It can be unpinned like any other folder.
- **Quick access in your order**: drag an entry onto another to move it there, or use *Move up* / *Move down* from its context menu. The order is stored and shows in the sidebar and in the Home tiles; an entry that is unpinned and pinned again comes back where it was.
- **Cloud tiles say what they are**: a Google Drive, Dropbox or Box mount under `~/Library/CloudStorage` no longer shows the "OneDrive" label on Home — each provider reports its own name, iCloud Drive included.
- **Breadcrumb chevrons survive sleeping shares**: the subfolder menu opens from the cache with a "Waiting for the network drive…" entry instead of listing the share on the main thread and freezing every window.
- **Shelf and workspaces start without the network**: shelved items on a NAS are hydrated in the background (launch used to block on a sleeping share), and a zip tab saved in a workspace restores as the archive view it was — with the zip gone it lands on Home instead of a phantom folder.
- **Group by** is real: Name, Type, Date modified (Today, Yesterday, Earlier this week, and so on) and Size (Tiny to Gigantic), with collapsible section headers in Details, as in Explorer. Arrow keys follow the on-screen order, including folded groups.
- **Cloud drives in the sidebar**: iCloud Drive and every provider under `~/Library/CloudStorage` (OneDrive, each Google Drive account, Dropbox...) get their own entry under Gallery.
- **Navigation pane expands only on request**: the folder tree opens a folder only when you click its chevron in the sidebar; browsing, expanding or opening folders in the main pane never grows it. The tree is cached so it does not flicker or rescan.
- **User folders resolved through the system**: Desktop, Documents and the others still work when they have been moved or are symlinks.
- Home and This PC watch `/Volumes`, so an unplugged drive disappears instead of lingering.
- **No stale folders after idle**: returning to the app or waking the Mac lists the open folder again (a NAS that dropped its session silences the folder watcher), a slow listing can no longer overwrite a newer one, and a file rewritten in place shows its new size and date.
- **Snappier clicks**: a click selects at once instead of waiting out the double-click interval (only the slow-click rename waits); rows redraw only when their own selection, rename or cut state changes; the sidebar no longer re-reads cloud folders on every click; thumbnails follow a file's modification date, so an edited image shows its new contents.
- **Tabs**: right-click menu (duplicate, paste into tab, close), drop files onto a tab to land them in its folder, `Ctrl+Shift+T` reopens the last closed tab, a closed tab before the active one no longer changes the selection.
- **Every folder opens at the top**: the list no longer keeps the scroll position of the previous folder, so a short folder opened from the bottom of a long one is no longer shown blank.
- `Ctrl+Scroll` zooms icons in discrete steps instead of a continuous, jumpy scale.

**Selection and input**
- **Menus and dialogs work from the keyboard**: arrows, `Enter` and `Esc`; controls carry names for VoiceOver.
- **Quick Look**: `Space` previews the selected files like in the Finder (`Space` or `Esc` closes, arrows move along the selection); `Ctrl+Space` toggles the selection.
- `Shift`/`Ctrl`/`Cmd`+click uses the modifiers held **at press time**, so a quick click-and-release no longer collapses a multi-selection.
- Rubber-band selection no longer swallows clicks on open menus, and picks the right window when two Explorers are open.
- Inline rename commits on focus loss — a click anywhere outside the field (another file, empty space, the toolbar, the other pane) finishes the name without Esc, and that same click never reopens the edit; case-only renames work on case-insensitive APFS; shortcut re-mapping detects real conflicts.
- Column, pane-divider and details-pane resize track the pointer 1:1 (they used to compound).

**Network browsing**
- **Network page** with the machines the Mac finds on its own (Bonjour `_smb._tcp`/`_afpovertcp._tcp` plus an optional LAN scan), mounted shares and saved servers; tiles open into the shares, mounting through macOS without the Finder.
- **This PC keeps only local drives**; network volumes live under Network, as in Explorer.
- **Background listing**: opening a remote folder never blocks the UI; the wait card covers it until the items arrive.
- **Hide a computer**: right-click a Network tile and choose *Don't show on Network*; the link under the list (*Show hidden computers*) brings hidden ones back.
- **A NAS that is switched off no longer freezes anything**: with its share still mounted, Home, the sidebar, This PC, the folder that contains the mount point and the links that lead to it used to hang the window for minutes, at launch too. The main thread now relies on the kernel's mount table alone (`Mounts.swift`); the dead share shows the wait card in its own tab, says after 30 seconds that it is not available, with *Try again*, and still fills in if the server was only asleep. A share mounted inside a local folder is listed there without a date.
- **Workers for the rest**: watching a remote folder, refreshing a background tab after a paste or an undo, and resolving a just-mounted share all run on workers — the main thread never waits on a NAS that does not answer.
- **LAN scan hardened**: a /31 or /32 address on the active interface no longer crashes the Network page, the probe crew is capped instead of spawning one blocked thread per host, and no debug files are written.

**Updates and distribution**
- **Update notification**: the app checks the GitHub Releases of the fork at launch (at most once a day) and from the app menu, and lets you skip a version.
- **One-click self-update**: it downloads the release, verifies it, replaces the installed app and reopens it. If that is not possible it opens the download page instead. A fork can point the check elsewhere with the `FEUpdateRepo` key in `Info.plist`.
- **Notarized releases** from 1.3.1: Developer ID signature, `Tools/release.sh` signs, notarizes and staples, `Tools/package.sh` builds the zip.
- `build.sh` builds arm64 for macOS 14+, checks that `swiftc` exists, and passes `FE_VERSION` to the bundle so the About panel shows the real version.
- **CI** on GitHub Actions: the release artifact is verified when a release is published — Developer ID signature, notarization ticket, staple, and the self-test suite run again on the very binary the updater serves. The push-time gate runs locally (`Tools/check.sh`, wired to a pre-push hook), so nothing waits in a runner queue.
- The README now says plainly that building needs a full Xcode, not just the Command Line Tools.

**Localisation**
- The interface is translated into 16 languages, with a language picker in Settings, automatic detection of the macOS language and an English fallback.

**Tests**
- The self-test suite grew from 49 to 305 checks, covering grouping, modifier capture at press time, hostile archive names, self-copy refusal and the tab and transfer paths.

Ideas and behaviours borrowed from other open-source Mac explorers (MacXplorer, MaXplorer, MacExplorer, explorer-macos) were **reimplemented from scratch**; no code from GPL projects is included.

## Credits

**Developed by [AlexTech](https://www.alextech.ai/)** · [info@alextech.ai](mailto:info@alextech.ai) · [github.com/Swallow74/file-explorer-mac](https://github.com/Swallow74/file-explorer-mac)

<sub>Based on the original [windows-explorer-mac](https://github.com/gmazaratti/windows-explorer-mac) by Alex Degryse, under the Apache License 2.0.</sub>

Not affiliated with or endorsed by Microsoft. Windows, Windows 11, File Explorer, Segoe and Fluent are trademarks of Microsoft Corporation. All artwork in this project is original: the app icon is drawn from scratch by `Tools/MakeIcon.swift`, and the in-app iconography is original vector work laid out on Fluent's design grid.

## License

[Apache License 2.0](LICENSE).

- Copyright 2026 AlexTech (Alessandro Del Rosso), see [Changes in this fork](#changes-in-this-fork).
- Original work copyright 2026 Alex Degryse.

You are free to use, modify and redistribute it, including commercially. In
return the licence requires that the [NOTICE](NOTICE) file travels with any copy
or derivative you distribute, which credits the original author and links back to the
original repository. If you ship it inside an app, that notice belongs in your
acknowledgements screen.
