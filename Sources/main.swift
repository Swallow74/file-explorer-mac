import AppKit

_ = Settings.shared   // picks the language, before anything asks for text

if ProcessInfo.processInfo.environment[AskPass.flag] != nil { AskPass.run() }

// Windows never restores an Explorer window on relaunch, and the macOS
// restore prompt would block startup after an unclean exit.
UserDefaults.standard.register(defaults: ["ApplePersistenceIgnoreState": true])

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
