import Foundation

/// Top-level namespace for the Claude Switch core engine.
///
/// The core is intentionally UI-free so it can be unit tested against a fake
/// home directory and an in-memory keychain. The app target (`ClaudeSwitch`)
/// depends on this library and adds the AppKit/SwiftUI menu bar shell.
public enum ClaudeSwitchCore {
    public static let version = "0.1.0"
}
