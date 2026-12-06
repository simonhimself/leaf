import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Entry point. `Leaf --snapshot <in.md> <out.png> <light|dark>` renders a file to PNG
/// without opening a window (used to check rendering headlessly); otherwise the normal app runs.
@main
enum Main {
    static func main() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--snapshot"), args.count > i + 3 {
            Snapshot.run(input: args[i + 1], output: args[i + 2], dark: args[i + 3] == "dark")
        } else {
            LeafApp.main()
        }
    }
}

/// SwiftUI provides the menus; windows are managed by `Windows` (plain NSWindows, no
/// NSDocument). That is deliberate: NSDocument autosaves and shows its own conflict
/// dialogs, but Leaf only ever writes a file when you press ⌘S.
struct LeafApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var recents = Recents.shared

    var body: some Scene {
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing: .appSettings) {}
                CommandGroup(after: .appInfo) {
                    Button("Make Leaf the Default Markdown App") { DefaultApp.makeDefault() }
                }
                CommandGroup(replacing: .newItem) {
                    Button("Open\u{2026}") { Windows.shared.showOpenPanel() }
                        .keyboardShortcut("o")
                    Menu("Open Recent") {
                        ForEach(recents.urls, id: \.self) { url in
                            Button(url.lastPathComponent) { Windows.shared.open(url) }
                        }
                        if !recents.urls.isEmpty { Divider() }
                        Button("Clear Menu") { recents.clear() }
                            .disabled(recents.urls.isEmpty)
                    }
                }
                CommandGroup(replacing: .saveItem) {
                    Button("Close") { NSApp.keyWindow?.performClose(nil) }
                        .keyboardShortcut("w")
                    Button("Save") { WebCoordinator.key?.save() }
                        .keyboardShortcut("s")
                }
                // Menu items route to the editor in the front window.
                CommandGroup(replacing: .undoRedo) {
                    Button("Undo") { WebCoordinator.key?.run("undo") }
                        .keyboardShortcut("z")
                    Button("Redo") { WebCoordinator.key?.run("redo") }
                        .keyboardShortcut("z", modifiers: [.command, .shift])
                }
                CommandGroup(after: .pasteboard) {
                    Divider()
                    Button("Find\u{2026}") { WebCoordinator.key?.run("find") }
                        .keyboardShortcut("f")
                }
                CommandGroup(after: .toolbar) {
                    Button("Toggle Night Mode") { Theme.shared.toggle() }
                        .keyboardShortcut("d", modifiers: [.command, .shift])
                }
            }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Theme.shared.start()
        // Launched without a file (e.g. from the Dock): offer the Open panel.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            if Windows.shared.isEmpty { Windows.shared.showOpenPanel() }
        }
    }

    /// Finder double-click, `open file.md`, drag onto the Dock icon.
    func application(_ application: NSApplication, open urls: [URL]) {
        urls.forEach { Windows.shared.open($0) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { Windows.shared.showOpenPanel() }
        return true
    }

    /// Asks before quitting when any window has unsaved changes.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let unsaved = WebCoordinator.unsaved
        guard !unsaved.isEmpty else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = unsaved.count == 1
            ? "You have unsaved changes in 1 file."
            : "You have unsaved changes in \(unsaved.count) files."
        alert.informativeText = "Save them before quitting?"
        alert.addButton(withTitle: "Save All")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Don't Save")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            var remaining = unsaved.count, allOK = true
            for c in unsaved {
                c.save { ok in
                    allOK = allOK && ok
                    remaining -= 1
                    if remaining == 0 { sender.reply(toApplicationShouldTerminate: allOK) }
                }
            }
            return .terminateLater
        case .alertThirdButtonReturn:
            return .terminateNow
        default:
            return .terminateCancel
        }
    }
}

// MARK: - Windows

@MainActor
final class Windows {
    static let shared = Windows()
    private var controllers: [DocumentWindow] = []
    var isEmpty: Bool { controllers.isEmpty }

    func open(_ url: URL) {
        let url = url.standardizedFileURL
        if let existing = controllers.first(where: { $0.url == url }) {
            existing.window.makeKeyAndOrderFront(nil)
            return
        }
        let text: String
        do {
            let data = try Data(contentsOf: url)
            text = String(decoding: data, as: UTF8.self)
        } catch {
            NSAlert(error: error).runModal()
            return
        }
        let controller = DocumentWindow(url: url, text: text, cascadeFrom: NSApp.keyWindow) { [weak self] closed in
            self?.controllers.removeAll { $0 === closed }
        }
        controllers.append(controller)
        Recents.shared.add(url)
        controller.window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func showOpenPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.markdown, .plainText]
        panel.allowsMultipleSelection = true
        panel.message = "Choose Markdown files to open"
        guard panel.runModal() == .OK else { return }
        panel.urls.forEach(open)
    }
}

/// One file, one window. Owns the close check for unsaved changes.
@MainActor
final class DocumentWindow: NSObject, NSWindowDelegate {
    let url: URL
    let window: NSWindow
    private let model = EditorModel()
    private let onClose: (DocumentWindow) -> Void

    init(url: URL, text: String, cascadeFrom other: NSWindow?, onClose: @escaping (DocumentWindow) -> Void) {
        self.url = url
        self.onClose = onClose
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 920),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        super.init()
        window.title = url.lastPathComponent // used by the Window menu and Mission Control
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 420, height: 300)
        // While resizing, the web view can lag a frame; paint the gap in the theme colour, not black.
        window.backgroundColor = Palette.nsColor
        window.tabbingMode = .preferred
        window.contentView = NSHostingView(rootView: ReaderView(initialText: text, fileURL: url, model: model))
        window.delegate = self
        if let other {
            window.setFrameTopLeftPoint(window.cascadeTopLeft(from: NSPoint(x: other.frame.minX, y: other.frame.maxY)))
        } else {
            window.center()
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard model.dirty, let coordinator = WebCoordinator.for(window: window) else { return true }
        coordinator.confirmClose { [weak self] ok in
            if ok { self?.window.close() } // close() skips this check
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        onClose(self)
    }
}

/// Open Recent, kept in the system's recent-documents list (also shown on the Dock icon).
@MainActor @Observable
final class Recents {
    static let shared = Recents()
    private(set) var urls: [URL] = NSDocumentController.shared.recentDocumentURLs

    func add(_ url: URL) {
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
        urls = NSDocumentController.shared.recentDocumentURLs
    }

    func clear() {
        NSDocumentController.shared.clearRecentDocuments(nil)
        urls = []
    }
}

extension UTType {
    /// The system's Markdown type (.md, .markdown, …). Also declared in Info.plist as a fallback.
    static let markdown = UTType(importedAs: "net.daringfireball.markdown")
}

enum DefaultApp {
    /// Asks macOS to open .md files with Leaf. macOS may show its own confirmation.
    @MainActor static func makeDefault() {
        NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: .markdown) { error in
            DispatchQueue.main.async {
                let alert = NSAlert()
                if let error {
                    alert.messageText = "Couldn't make Leaf the default"
                    alert.informativeText = error.localizedDescription
                } else {
                    alert.messageText = "Leaf now opens Markdown files"
                }
                alert.runModal()
            }
        }
    }
}
