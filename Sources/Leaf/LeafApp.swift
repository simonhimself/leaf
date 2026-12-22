import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Entry point. `Leaf --snapshot <in.md> <out.png> <light|dark>` renders a file to PNG
/// without opening a window (used to check rendering headlessly); otherwise the normal app runs.
@main
enum Main {
    static func main() {
        LaunchTiming.mark("main")
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--snapshot"), args.count > i + 3 {
            Snapshot.run(input: args[i + 1], output: args[i + 2], dark: args[i + 3] == "dark")
        } else {
            MainActor.assumeIsolated { runApp() }
        }
    }

    /// A plain AppKit start (no SwiftUI App/Scene: that added ~100 ms to every launch).
    /// The window is managed by `Library`: a plain NSWindow, no NSDocument. That is
    /// deliberate: NSDocument autosaves and shows its own conflict dialogs, but Leaf only
    /// ever writes a file when you press ⌘S.
    @MainActor private static func runApp() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate // weak; `delegate` lives until run() returns
        app.setActivationPolicy(StayReady.isOn ? .accessory : .regular) // see StayReady
        // First thing: WebKit's helper process takes the longest to start, so let it start
        // in parallel while AppKit finishes launching and delivers the file to open.
        EditorPool.warmUp()
        LaunchTiming.mark("web view created")
        MainMenu.shared.install()
        LaunchTiming.mark("menus installed")
        withExtendedLifetime(delegate) { app.run() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        LaunchTiming.mark("didFinishLaunching")
        Theme.shared.start()
        // After the first file is on screen, so it doesn't slow a cold start.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { StatusItem.shared.update() }
        LaunchTiming.mark("theme started")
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
        if StayReady.isOn, StayReady.launchedQuietly, Library.shared.isEmpty {
            StayReady.standBy() // wait quietly for the first file
            return
        }
        // Launched without a file (e.g. from the Dock): offer the Open panel.
        Library.shared.offerOpenPanelIfEmpty()
    }

    /// Finder double-click, `open file.md`, drag onto the Dock icon.
    func application(_ application: NSApplication, open urls: [URL]) {
        urls.forEach { Library.shared.open($0) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { Library.shared.offerOpenPanelIfEmpty() }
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
        coordinator = EditorPool.take()
        coordinator.show(text: text, fileURL: url, dark: Theme.shared.isDark, watch: true, model: model)
    }
}

/// All open files live in one window; the sidebar appears once there are two or more.
@MainActor @Observable
final class Library {
    static let shared = Library()
    private(set) var docs: [OpenDoc] = []
    private(set) var selectedID: OpenDoc.ID?
    @ObservationIgnored private var window: LibraryWindow?
    @ObservationIgnored private var openPanel: NSOpenPanel?

    var selected: OpenDoc? { docs.first { $0.id == selectedID } }
    var isEmpty: Bool { docs.isEmpty }

    func open(_ url: URL) {
        let url = url.standardizedFileURL
        openPanel?.cancel(nil) // a file arrived some other way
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
        LaunchTiming.mark("file read")
        let doc = OpenDoc(url: url, text: text)
        docs.append(doc)
        select(doc)
        LaunchTiming.mark("selected")
        showWindow()
        LaunchTiming.mark("window ordered front")
        // Talks to a system service, so not while the user is waiting for the window.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
        }
    }

    /// Not modal on purpose: a modal panel would hold back files opened from Finder.
    func showOpenPanel() {
        StayReady.wake()
        NSApp.activate()
        if let openPanel { return openPanel.makeKeyAndOrderFront(nil) }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.markdown, .plainText]
        panel.allowsMultipleSelection = true
        panel.message = "Choose Markdown files to open"
        openPanel = panel
        panel.begin { [weak self] response in
            self?.openPanel = nil
            if response == .OK { panel.urls.forEach { self?.open($0) } }
        }
    }

    /// Offer the Open panel, unless a file arrives in the next moment (macOS can deliver
    /// "app opened" just before the file itself).
    func offerOpenPanelIfEmpty() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [self] in
            if isEmpty { showOpenPanel() }
        }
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

    /// Close every file (asking about unsaved ones), then call `done` unless cancelled.
    func closeAll(done: @escaping () -> Void) {
        confirmCloseAll { [weak self] ok in
            guard ok else { return }
            self?.openPanel?.cancel(nil)
            self?.window?.window.close()
            done()
        }
    }

    fileprivate func windowClosed() {
        // The window object is kept (hidden) and reused: rebuilding it slows the next open.
        docs.removeAll()
        selectedID = nil
        window?.window.isDocumentEdited = false
        // Without a Dock icon there's nothing left to be in front of: return to the last app.
        if StayReady.isOn { DispatchQueue.main.async { if self.isEmpty, self.openPanel == nil { StayReady.standBy() } } }
    }

    /// Build the window ahead of the first file (used when waiting in the background).
    func prepareWindow() {
        if window == nil { window = LibraryWindow(library: self) }
        window?.window.contentView?.layoutSubtreeIfNeeded()
    }

    func showWindow() {
        StayReady.wake()
        LaunchTiming.mark("awake")
        if window == nil { window = LibraryWindow(library: self) }
        if let doc = selected { window?.window.title = doc.url.lastPathComponent }
        window?.window.makeKeyAndOrderFront(nil)
        // The user just asked for this file. An app without a Dock icon isn't always given
        // focus by the plain activate(), which would leave the window behind others.
        NSApp.activate(ignoringOtherApps: true)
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
