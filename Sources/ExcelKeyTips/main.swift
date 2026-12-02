import AppKit

// Entry point: menu-bar-only (accessory) app. The delegate must stay strongly referenced.
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
