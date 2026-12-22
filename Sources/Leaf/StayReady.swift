import AppKit
import ServiceManagement

/// "Stay Ready in the Background" (Leaf menu, off by default).
///
/// Starting any WebKit app from nothing takes most of a second, nearly all of it macOS
/// starting processes. A Leaf that is already running shows a file in a few hundredths. So
/// with this on, ⌘Q closes the files but keeps the process and one prepared editor, and Leaf
/// starts the same quiet way at login. Leaf then lives in the menu bar (StatusItem), never
/// in the Dock. macOS shows no File/Edit menus for such an app, but their shortcuts still work.
///
/// Only ⌘Q does this. "Quit Completely" (menu bar icon or ⌥⌘Q), logging out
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
        applyPresence()
        if !on, Library.shared.isEmpty { NSApp.activate() } // now in the Dock; show its menus
        if on, !Library.shared.isEmpty { Library.shared.showWindow() } // leaving the Dock can hide it
    }

    /// Menu bar icon when on, Dock icon when off.
    static func applyPresence() {
        let policy: NSApplication.ActivationPolicy = isOn ? .accessory : .regular
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
        StatusItem.shared.update()
    }

    /// ⌘Q with the setting on: ask about unsaved files, close them, then wait.
    static func quitOrStandBy() {
        guard isOn else { return NSApp.terminate(nil) }
        Library.shared.closeAll { standBy() }
    }

    /// No windows, one prepared editor.
    static func standBy() {
        NSApp.hide(nil) // hands focus back to the previous app
        EditorPool.warmUp()
        Library.shared.prepareWindow()
    }

    /// Undo the hiding done by standBy.
    static func wake() {
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
    }

    /// True when Leaf should start waiting without showing anything: started by macOS at login,
    /// or with --standby (build.sh). Only valid in applicationDidFinishLaunching.
    static var launchedQuietly: Bool {
        if CommandLine.arguments.contains("--standby") { return true }
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == AEEventID(kAEOpenApplication) else { return false }
        return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
            == OSType(keyAELaunchedAsLogInItem)
    }
}
