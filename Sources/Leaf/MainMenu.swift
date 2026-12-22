import AppKit

/// The menu bar, built directly in AppKit. SwiftUI's App/Scene/commands did this before, but
/// starting that machinery added a noticeable delay to every launch.
@MainActor
final class MainMenu: NSObject, NSMenuDelegate, NSMenuItemValidation {
    static let shared = MainMenu()
    private let recentMenu = NSMenu(title: "Open Recent")

    func install() {
        let bar = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            holder.submenu = menu
            bar.addItem(holder)
            return menu
        }

        let services = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        services.submenu = NSMenu(title: "Services")
        NSApp.servicesMenu = services.submenu
        // Shown in place of "Quit Leaf" while ⌥ is held; only differs with Stay Ready on.
        let quitCompletely = system("Quit Completely", #selector(NSApplication.terminate(_:)), "q", [.command, .option])
        quitCompletely.isAlternate = true
        _ = add("Leaf", [
            system("About Leaf", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            item("Make Leaf the Default Markdown App", #selector(makeDefault)),
            item("Stay Ready in the Background", #selector(toggleStayReady)),
            .separator(), services, .separator(),
            system("Hide Leaf", #selector(NSApplication.hide(_:)), "h"),
            system("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            system("Show All", #selector(NSApplication.unhideAllApplications(_:))),
            .separator(),
            item("Quit Leaf", #selector(quit), "q"),
            quitCompletely,
        ])

        // Filled in when opened (menuNeedsUpdate), so launch never waits for the recents list.
        recentMenu.delegate = self
        let recent = NSMenuItem(title: "Open Recent", action: nil, keyEquivalent: "")
        recent.submenu = recentMenu
        _ = add("File", [
            item("Open\u{2026}", #selector(open), "o"), recent, .separator(),
            item("Close File", #selector(closeFile), "w"),
            item("Save", #selector(save), "s"),
        ])

        // Cut/copy/paste go to whatever has focus; undo, redo and find go to the editor.
        _ = add("Edit", [
            item("Undo", #selector(undoEdit), "z"),
            item("Redo", #selector(redoEdit), "z", [.command, .shift]),
            .separator(),
            system("Cut", #selector(NSText.cut(_:)), "x"),
            system("Copy", #selector(NSText.copy(_:)), "c"),
            system("Paste", #selector(NSText.paste(_:)), "v"),
            system("Delete", #selector(NSText.delete(_:))),
            system("Select All", #selector(NSText.selectAll(_:)), "a"),
            .separator(),
            item("Find\u{2026}", #selector(find), "f"),
        ])

        _ = add("View", [
            item("Actual Size", #selector(actualSize), "0"),
            // "=" is the ⌘+ key on Mac keyboards (works with or without Shift).
            item("Bigger", #selector(bigger), "="),
            item("Smaller", #selector(smaller), "-"),
            .separator(),
            item("Toggle Markdown Source", #selector(toggleSource), "e"),
            item("Toggle Night Mode", #selector(toggleNight), "d", [.command, .shift]),
            .separator(),
            system("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
        ])

        NSApp.windowsMenu = add("Window", [
            system("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            system("Zoom", #selector(NSWindow.performZoom(_:))),
            .separator(),
            // ⌃Tab / ⌃⇧Tab also work; see the key monitor in AppDelegate.
            item("Next File", #selector(nextFile), "]", [.command, .shift]),
            item("Previous File", #selector(previousFile), "[", [.command, .shift]),
            .separator(),
            system("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))),
        ])
        NSApp.helpMenu = add("Help", [])
        NSApp.mainMenu = bar
    }

    /// An item handled by this object.
    private func item(_ title: String, _ action: Selector, _ key: String = "",
                      _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let i = system(title, action, key, mods)
        i.target = self
        return i
    }

    /// An item handled by macOS through the responder chain.
    private func system(_ title: String, _ action: Selector, _ key: String = "",
                        _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.keyEquivalentModifierMask = mods
        return i
    }

    // MARK: Open Recent (the system's recent-documents list, also shown on the Dock icon)

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let urls = NSDocumentController.shared.recentDocumentURLs
        for url in urls {
            let i = item(url.lastPathComponent, #selector(openRecent(_:)))
            i.representedObject = url
            i.toolTip = url.path
            menu.addItem(i)
        }
        if !urls.isEmpty { menu.addItem(.separator()) }
        menu.addItem(item("Clear Menu", #selector(clearRecent)))
    }

    func validateMenuItem(_ i: NSMenuItem) -> Bool {
        switch i.action {
        case #selector(toggleStayReady):
            i.state = StayReady.isOn ? .on : .off
            i.toolTip = "Files open almost instantly. Leaf keeps running after \u{2318}Q and starts at login."
            return true
        case #selector(clearRecent): return !NSDocumentController.shared.recentDocumentURLs.isEmpty
        case #selector(save), #selector(undoEdit), #selector(redoEdit), #selector(find):
            return WebCoordinator.key != nil
        case #selector(closeFile), #selector(toggleSource): return Library.shared.selected != nil
        case #selector(nextFile), #selector(previousFile): return Library.shared.docs.count > 1
        default: return true
        }
    }

    // MARK: Actions

    @objc private func toggleStayReady() { StayReady.toggle() }
    @objc private func quit() { StayReady.quitOrStandBy() }
    @objc private func makeDefault() { DefaultApp.makeDefault() }
    @objc private func open() { Library.shared.showOpenPanel() }
    @objc private func openRecent(_ i: NSMenuItem) { (i.representedObject as? URL).map(Library.shared.open) }
    @objc private func clearRecent() { NSDocumentController.shared.clearRecentDocuments(nil) }
    @objc private func closeFile() { Library.shared.closeSelected() }
    @objc private func save() { WebCoordinator.key?.save() }
    @objc private func undoEdit() { WebCoordinator.key?.run("undo") }
    @objc private func redoEdit() { WebCoordinator.key?.run("redo") }
    @objc private func find() { WebCoordinator.key?.run("find") }
    @objc private func actualSize() { TextSize.set(1) }
    @objc private func bigger() { TextSize.step(1) }
    @objc private func smaller() { TextSize.step(-1) }
    @objc private func toggleSource() { Library.shared.selected?.toggleSource() }
    @objc private func toggleNight() { Theme.shared.toggle() }
    @objc private func nextFile() { Library.shared.selectAdjacent(1) }
    @objc private func previousFile() { Library.shared.selectAdjacent(-1) }
}
