import AppKit
import ServiceManagement

/// "Stay Ready in the Background" (Leaf menu, off by default).
///
/// Starting any WebKit app from nothing takes most of a second, nearly all of it macOS
/// starting processes. A Leaf that is already running shows a file in a few hundredths. So
/// with this on, ⌘Q closes the files and removes Leaf from the Dock but keeps the process and
/// one prepared editor, and Leaf starts the same quiet way at login.
///
/// Only ⌘Q / Leaf → Quit does this. "Quit Completely" (⌥⌘Q), the Dock's Quit, logging out
/// and `tell application "Leaf" to quit` all end the process as usual.
@MainActor
enum StayReady {
    private static let key = "StayReady"

    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    static func toggle() {
        let on = !isOn
        UserDefaults.standard.set(on, forKey: key)
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            // Still works until the next restart; only the start at login is missing.
            NSLog("Leaf: login item change failed: \(error)")
        }
    }

    /// ⌘Q with the setting on: ask about unsaved files, close them, then leave the Dock.
    static func quitOrStandBy() {
        guard isOn else { return NSApp.terminate(nil) }
        Library.shared.closeAll { standBy() }
    }

    /// No windows, no Dock icon, one prepared editor.
    static func standBy() {
        NSApp.hide(nil) // hands focus back to the previous app
        NSApp.setActivationPolicy(.accessory)
        EditorPool.warmUp()
        Library.shared.prepareWindow()
    }

    /// Back to a normal app with a Dock icon and menu bar.
    static func wake() {
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
    }

    /// True when macOS started Leaf at login (only valid in applicationDidFinishLaunching).
    static var launchedAtLogin: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == AEEventID(kAEOpenApplication) else { return false }
        return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
            == OSType(keyAELaunchedAsLogInItem)
    }
}
