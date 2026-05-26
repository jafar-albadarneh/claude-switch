import AppKit

// Menu-bar-only app. `.accessory` keeps us out of the Dock and the app switcher
// even when launched directly (the bundle Info.plist also sets LSUIElement).
//
// Top-level executable code starts on the main thread, which is the main actor's
// executor, so assumeIsolated is safe here and lets us touch the main-actor APIs
// (AppKit) and our @MainActor delegate. `run()` blocks until quit, so the local
// delegate stays retained for the whole app lifetime even though NSApp holds it weakly.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
