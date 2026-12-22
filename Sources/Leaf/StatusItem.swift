import AppKit

/// The leaf icon in the menu bar, shown while "Stay Ready in the Background" is on. Leaf has
/// no Dock icon then, so this is also the way back to an open window behind other apps.
@MainActor
final class StatusItem: NSObject, NSMenuDelegate {
    static let shared = StatusItem()
    private var item: NSStatusItem?

    /// Show or remove the icon to match the setting.
    func update() {
        if StayReady.isOn, item == nil {
            let new = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            let image = NSImage(systemSymbolName: "leaf", accessibilityDescription: "Leaf")
            image?.isTemplate = true // follows the menu bar's light/dark colour
            new.button?.image = image
            new.button?.toolTip = "Leaf"
            let menu = NSMenu()
            menu.delegate = self
            new.menu = menu
            item = new
        } else if !StayReady.isOn, let old = item {
            NSStatusBar.system.removeStatusItem(old)
            item = nil
        }
    }

    /// Rebuilt each time it opens, so open and recent files are always current.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let docs = Library.shared.docs
        if !docs.isEmpty {
            menu.addItem(.sectionHeader(title: "Open Files"))
            for doc in docs {
                let i = file(doc.url)
                i.state = doc.id == Library.shared.selectedID ? .on : .off
                menu.addItem(i)
            }
            menu.addItem(.separator())
        }
        menu.addItem(entry("Open\u{2026}", #selector(openPanel)))
        let recent = NSMenuItem(title: "Open Recent", action: nil, keyEquivalent: "")
        recent.submenu = NSMenu()
        let urls = NSDocumentController.shared.recentDocumentURLs
        urls.forEach { recent.submenu?.addItem(file($0)) }
        recent.isEnabled = !urls.isEmpty
        menu.autoenablesItems = false
        menu.addItem(recent)
        menu.addItem(.separator())
        let stay = entry("Stay Ready in the Background", #selector(toggleStayReady))
        stay.state = .on
        menu.addItem(stay)
        menu.addItem(entry("Quit Completely", #selector(quit)))
    }

    private func entry(_ title: String, _ action: Selector) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
        i.target = self
        return i
    }

    private func file(_ url: URL) -> NSMenuItem {
        let i = entry(url.lastPathComponent, #selector(openFile(_:)))
        i.representedObject = url
        i.toolTip = url.path
        return i
    }

    /// Library.open also brings an already-open file to the front.
    @objc private func openFile(_ i: NSMenuItem) { (i.representedObject as? URL).map(Library.shared.open) }
    @objc private func openPanel() { Library.shared.showOpenPanel() }
    @objc private func toggleStayReady() { StayReady.toggle() }
    @objc private func quit() { NSApp.terminate(nil) }
}
