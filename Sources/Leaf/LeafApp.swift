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

/// SwiftUI provides the menus; the window is managed by `Library` (a plain NSWindow, no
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
                    Button("Open\u{2026}") { Library.shared.showOpenPanel() }
                        .keyboardShortcut("o")
                    Menu("Open Recent") {
                        ForEach(recents.urls, id: \.self) { url in
                            Button(url.lastPathComponent) { Library.shared.open(url) }
                        }
                        if !recents.urls.isEmpty { Divider() }
                        Button("Clear Menu") { recents.clear() }
                            .disabled(recents.urls.isEmpty)
                    }
                }
                CommandGroup(replacing: .saveItem) {
                    Button("Close File") { Library.shared.closeSelected() }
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
                CommandGroup(before: .windowList) {
                    // ⌃Tab / ⌃⇧Tab also work; see the key monitor in AppDelegate.
                    Button("Next File") { Library.shared.selectAdjacent(1) }
                        .keyboardShortcut("]", modifiers: [.command, .shift])
                    Button("Previous File") { Library.shared.selectAdjacent(-1) }
                        .keyboardShortcut("[", modifiers: [.command, .shift])
                    Divider()
                }
                CommandGroup(after: .toolbar) {
                    Button("Actual Size") { TextSize.set(1) }
                        .keyboardShortcut("0")
                    // "=" is the ⌘+ key on Mac keyboards (works with or without Shift).
                    Button("Bigger") { TextSize.step(1) }
                        .keyboardShortcut("=")
                    Button("Smaller") { TextSize.step(-1) }
                        .keyboardShortcut("-")
                    Divider()
                    Button("Toggle Markdown Source") { Library.shared.selected?.toggleSource() }
                        .keyboardShortcut("e")
                    Button("Toggle Night Mode") { Theme.shared.toggle() }
                        .keyboardShortcut("d", modifiers: [.command, .shift])
                }
            }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Theme.shared.start()
        // ⌃Tab / ⌃⇧Tab switch files. The web view would swallow these before the menu sees
        // them, so catch them here first.
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let mods = event.modifierFlags.intersection([.control, .shift, .command, .option])
            guard event.keyCode == 48, mods == .control || mods == [.control, .shift] else { return event }
            MainActor.assumeIsolated { Library.shared.selectAdjacent(mods.contains(.shift) ? -1 : 1) }
            return nil
        }
        // Files given on the command line (`Leaf.app/Contents/MacOS/Leaf a.md b.md`).
        for arg in CommandLine.arguments.dropFirst() where !arg.hasPrefix("-") {
            let url = URL(fileURLWithPath: arg)
            if FileManager.default.fileExists(atPath: url.path) { Library.shared.open(url) }
        }
        // Launched without a file (e.g. from the Dock): offer the Open panel.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            if Library.shared.isEmpty { Library.shared.showOpenPanel() }
        }
    }

    /// Finder double-click, `open file.md`, drag onto the Dock icon.
    func application(_ application: NSApplication, open urls: [URL]) {
        urls.forEach { Library.shared.open($0) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { Library.shared.showOpenPanel() }
        return true
    }

    /// Asks before quitting when any file has unsaved changes.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let unsaved = WebCoordinator.unsaved
        guard !unsaved.isEmpty else { return .terminateNow }
        UnsavedPrompt.run(unsaved, action: "quitting", in: nil) { ok in
            sender.reply(toApplicationShouldTerminate: ok)
        }
        return .terminateLater
    }
}

// MARK: - Window and open files

/// One open file: its editor (kept alive while open, so switching is instant and
/// keeps scroll position and undo history) and its unsaved-changes state.
@MainActor
final class OpenDoc: Identifiable {
    let id = UUID()
    let url: URL
    let model = EditorModel()
    let coordinator: WebCoordinator

    /// Raw Markdown view (⌘E) instead of the rendered page.
    func toggleSource() {
        model.source.toggle()
        coordinator.setSource(model.source)
    }

    init(url: URL, text: String) {
        self.url = url
        coordinator = WebCoordinator(text: text, fileURL: url, dark: Theme.shared.isDark, watch: true, model: model)
    }
}

/// All open files live in one window; the sidebar appears once there are two or more.
@MainActor @Observable
final class Library {
    static let shared = Library()
    private(set) var docs: [OpenDoc] = []
    private(set) var selectedID: OpenDoc.ID?
    @ObservationIgnored private var window: LibraryWindow?

    var selected: OpenDoc? { docs.first { $0.id == selectedID } }
    var isEmpty: Bool { docs.isEmpty }

    func open(_ url: URL) {
        let url = url.standardizedFileURL
        if let existing = docs.first(where: { $0.url == url }) {
            select(existing)
            showWindow()
            return
        }
        let text: String
        do {
            text = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        } catch {
            NSAlert(error: error).runModal()
            return
        }
        let doc = OpenDoc(url: url, text: text)
        docs.append(doc)
        Recents.shared.add(url)
        select(doc)
        showWindow()
    }

    func showOpenPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.markdown, .plainText]
        panel.allowsMultipleSelection = true
        panel.message = "Choose Markdown files to open"
        guard panel.runModal() == .OK else { return }
        panel.urls.forEach(open)
    }

    func select(_ doc: OpenDoc) {
        doc.coordinator.setDark(Theme.shared.isDark) // in case it missed a theme change
        var t = Transaction()
        t.disablesAnimations = true // switching files is instant
        withTransaction(t) { selectedID = doc.id }
        window?.window.title = doc.url.lastPathComponent // Window menu, Mission Control
    }

    /// ⌃Tab / ⌃⇧Tab: next or previous file in the sidebar.
    func selectAdjacent(_ step: Int) {
        guard docs.count > 1, let i = docs.firstIndex(where: { $0.id == selectedID }) else { return }
        select(docs[(i + step + docs.count) % docs.count])
    }

    /// ⌘W or the sidebar's ×: close one file, asking first if it has unsaved changes.
    func close(_ doc: OpenDoc) {
        guard doc.model.dirty else { return remove(doc) }
        select(doc) // show the file being asked about
        doc.coordinator.confirmClose { [weak self] ok in
            if ok { self?.remove(doc) }
        }
    }

    func closeSelected() {
        if let doc = selected { close(doc) } else { window?.window.close() }
    }

    private func remove(_ doc: OpenDoc) {
        guard let i = docs.firstIndex(where: { $0.id == doc.id }) else { return }
        docs.remove(at: i)
        if selectedID == doc.id {
            if docs.isEmpty { selectedID = nil } else { select(docs[min(i, docs.count - 1)]) }
        }
        if docs.isEmpty { window?.window.close() }
    }

    /// Red close button: closes every file, asking once if any have unsaved changes.
    func confirmCloseAll(done: @escaping (Bool) -> Void) {
        let unsaved = docs.filter { $0.model.dirty }
        guard !unsaved.isEmpty else { return done(true) }
        UnsavedPrompt.run(unsaved.map(\.coordinator), action: "closing", in: window?.window, done: done)
    }

    fileprivate func windowClosed() {
        docs.removeAll()
        selectedID = nil
        window = nil
    }

    private func showWindow() {
        if window == nil { window = LibraryWindow(library: self) }
        if let doc = selected { window?.window.title = doc.url.lastPathComponent }
        window?.window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
}

@MainActor
final class LibraryWindow: NSObject, NSWindowDelegate {
    let window: NSWindow
    private let library: Library

    init(library: Library) {
        self.library = library
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 920),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        super.init()
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 460, height: 300)
        // While resizing, the web view can lag a frame; paint the gap in the theme colour, not black.
        window.backgroundColor = Palette.nsColor
        window.tabbingMode = .disallowed // files go in the sidebar, not macOS tabs
        // A plain layer-backed view in the theme colour sits behind the SwiftUI content.
        // During a live resize the window server shows this colour immediately for newly
        // exposed areas, instead of black, while SwiftUI and WebKit catch up.
        let backing = BackingView()
        let host = NSHostingView(rootView: LibraryView(library: library))
        host.frame = backing.bounds
        host.autoresizingMask = [.width, .height]
        backing.addSubview(host)
        window.contentView = backing
        window.delegate = self
        window.setFrameAutosaveName("LeafMainWindow")
        if !window.setFrameUsingName("LeafMainWindow") { window.center() }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        library.confirmCloseAll { [weak self] ok in
            if ok { self?.window.close() }
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        library.windowClosed()
    }
}

/// Paints the Paper / Night background with a CALayer (see LibraryWindow).
final class BackingView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColor()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateColor()
    }
    private func updateColor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = Palette.nsColor.cgColor
        }
    }
}

/// "You have unsaved changes" with Save All / Cancel / Don't Save, for quitting or closing.
@MainActor
enum UnsavedPrompt {
    static func run(_ editors: [WebCoordinator], action: String, in window: NSWindow?,
                    done: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = editors.count == 1
            ? "You have unsaved changes in 1 file."
            : "You have unsaved changes in \(editors.count) files."
        alert.informativeText = "Save them before \(action)?"
        alert.addButton(withTitle: "Save All")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Don't Save")
        let handle: (NSApplication.ModalResponse) -> Void = { response in
            switch response {
            case .alertFirstButtonReturn:
                var remaining = editors.count, allOK = true
                for e in editors {
                    e.save { ok in
                        allOK = allOK && ok
                        remaining -= 1
                        if remaining == 0 { done(allOK) }
                    }
                }
            case .alertThirdButtonReturn: done(true)
            default: done(false)
            }
        }
        if let window { alert.beginSheetModal(for: window, completionHandler: handle) } else { handle(alert.runModal()) }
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

/// Text size (⌘+ / ⌘– / ⌘0), shared by all files and remembered between launches.
/// It never changes with the window size.
@MainActor
enum TextSize {
    private static let steps: [CGFloat] = [0.7, 0.8, 0.9, 1, 1.1, 1.25, 1.4, 1.6, 1.8, 2]
    private static let key = "TextZoom"

    static var zoom: CGFloat {
        let v = UserDefaults.standard.double(forKey: key)
        return v > 0 ? v : 1
    }

    static func step(_ dir: Int) {
        let i = steps.firstIndex { $0 >= zoom - 0.001 } ?? steps.count - 1
        set(steps[max(0, min(steps.count - 1, i + dir))])
    }

    static func set(_ value: CGFloat) {
        UserDefaults.standard.set(value, forKey: key)
        Library.shared.docs.forEach { $0.coordinator.webView.pageZoom = value }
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
