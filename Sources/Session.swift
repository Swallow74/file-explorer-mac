import AppKit

/// The windows, panes and tabs of the last run, reopened at the next start.
enum Session {
    private struct SavedWindow: Codable { var layout: Workspace; var frame: String }

    /// Test and screenshot runs neither read nor overwrite the user's session.
    static var active: Bool {
        Prefs.shared.restoreSession && !ProcessInfo.processInfo.environment.keys.contains { $0.hasPrefix("WINEXP_") }
    }

    static func save() {
        // The last window has already gone when the app quits by closing it;
        // it was saved just before.
        guard active, let data = snapshot() else { return }
        Store.defaults.set(data, forKey: "session")
    }

    static func snapshot() -> Data? {
        let saved = AppState.shared.open.map {
            SavedWindow(layout: Workspaces.capture($0.model, named: ""), frame: NSStringFromRect($0.window.frame))
        }
        return saved.isEmpty ? nil : try? JSONEncoder().encode(saved)
    }

    /// False when there was nothing to bring back.
    static func restore() -> Bool {
        guard active, let data = Store.defaults.data(forKey: "session") else { return false }
        return reopen(data)
    }

    static func reopen(_ data: Data) -> Bool {
        guard let saved = try? JSONDecoder().decode([SavedWindow].self, from: data), !saved.isEmpty else { return false }
        for w in saved {
            let window = AppState.shared.openNewWindow(layout: w.layout)
            let frame = NSRectFromString(w.frame)
            if frame.width >= window.minSize.width, frame.height >= window.minSize.height {
                window.setFrame(frame, display: true)
                clampToScreen(window)
            }
        }
        return true
    }
}
