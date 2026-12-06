import AppKit

/// Light = "Paper", dark = "Night".
///
/// Behaviour (deliberately no settings screen):
/// - By default the app follows the system appearance.
/// - The moon/sun button (⇧⌘D) overrides it for all windows.
/// - The next time the system itself switches light/dark, the override is dropped and
///   the app follows the system again. The override is not saved between launches.
@MainActor
final class Theme {
    static let shared = Theme()
    private var lastSystemDark: Bool

    private init() {
        lastSystemDark = Theme.systemIsDark()
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { Theme.shared.systemMayHaveChanged() }
        }
    }

    /// Call once at launch so the system-change observer is registered.
    func start() {}

    var isDark: Bool {
        NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    func toggle() { apply(!isDark) }

    /// macOS posts this notification for more than real light/dark switches, so only
    /// drop the manual override when the system's light/dark state actually changed.
    private func systemMayHaveChanged() {
        let now = Theme.systemIsDark()
        guard now != lastSystemDark else { return }
        lastSystemDark = now
        apply(nil)
    }

    /// The system-wide setting, independent of this app's NSApp.appearance override.
    private static func systemIsDark() -> Bool {
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
        let style = CFPreferencesCopyValue("AppleInterfaceStyle" as CFString, kCFPreferencesAnyApplication,
                                           kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? String
        return style == "Dark"
    }

    /// nil = follow the system.
    private func apply(_ dark: Bool?) {
        // Setting NSApp.appearance (rather than SwiftUI's preferredColorScheme) reliably
        // returns to "follow system" when cleared, and updates every window at once.
        NSApp.appearance = dark.map { NSAppearance(named: $0 ? .darkAqua : .aqua)! }
    }
}
