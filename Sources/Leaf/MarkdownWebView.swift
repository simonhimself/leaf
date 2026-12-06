import AppKit
import SwiftUI
import WebKit

/// Per-window state the SwiftUI chrome shows (the unsaved-changes dot).
@MainActor @Observable
final class EditorModel {
    var dirty = false
}

/// The page is a CodeMirror editor (Resources/web, built from editor-src/) running in the
/// system WebKit, not a bundled browser, so it opens instantly. Swift owns the file:
/// it reads, watches and saves it; the page only edits text. Bridge:
///   Swift → JS: leaf.load / reload / setTheme / getText / markSaved / undo / redo / find
///   JS → Swift: "leaf" message handler ({type: "dirty"} and {type: "open", url})
struct MarkdownWebView: NSViewRepresentable {
    let initialText: String
    let fileURL: URL?
    let dark: Bool
    let model: EditorModel

    func makeCoordinator() -> WebCoordinator {
        WebCoordinator(text: initialText, fileURL: fileURL, dark: dark, watch: true, model: model)
    }

    func makeNSView(context: Context) -> WKWebView { context.coordinator.webView }

    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.setDark(dark)
    }
}

@MainActor
final class WebCoordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    let webView: WKWebView
    let model: EditorModel?
    /// Last text known to be on disk (what "saved" means).
    private var diskText: String
    private let fileURL: URL?
    private var dark: Bool
    private var loaded = false
    private var watcher: FileWatcher?
    private let pageURL: URL
    /// Called after the first render (used by snapshot mode).
    var onRendered: (() -> Void)?

    /// Every open editor, so menu commands and the quit check can find them.
    private static var all = NSHashTable<WebCoordinator>.weakObjects()
    static var key: WebCoordinator? {
        all.allObjects.first { $0.webView.window != nil && $0.webView.window == NSApp.keyWindow }
            ?? all.allObjects.first { $0.webView.window == NSApp.mainWindow }
    }
    static var unsaved: [WebCoordinator] { all.allObjects.filter { $0.isDirty } }
    static func `for`(window: NSWindow) -> WebCoordinator? { all.allObjects.first { $0.webView.window === window } }

    var isDirty: Bool { model?.dirty ?? false }

    init(text: String, fileURL: URL?, dark: Bool, watch: Bool, model: EditorModel? = nil) {
        diskText = text
        self.fileURL = fileURL
        self.dark = dark
        self.model = model
        guard let page = Bundle.main.url(forResource: "reader", withExtension: "html", subdirectory: "web") else {
            fatalError("reader.html missing from the app bundle; build with ./build.sh")
        }
        pageURL = page

        let config = WKWebViewConfiguration()
        config.suppressesIncrementalRendering = true
        webView = WKWebView(frame: .zero, configuration: config)
        webView.setValue(false, forKey: "drawsBackground") // no white flash; SwiftUI paints behind
        webView.allowsMagnification = true
        webView.underPageBackgroundColor = Palette.nsColor // overscroll / resize gaps
        WebCoordinator.disableSmartSubstitutions(webView)
        super.init()
        config.userContentController.add(WeakMessageHandler(self), name: "leaf")
        webView.navigationDelegate = self
        // Read access to "/" lets relative images (./img.png) next to the .md file load.
        webView.loadFileURL(page, allowingReadAccessTo: URL(fileURLWithPath: "/"))
        WebCoordinator.all.add(self)

        if watch, let fileURL {
            watcher = FileWatcher(url: fileURL) { [weak self] in self?.reloadFromDisk() }
        }
    }

    /// Markdown is code-like: macOS "smart" typing would silently corrupt it
    /// ("---" → "—", '"' → '“', text replacements). WKWebView has these switches but
    /// doesn't publish them in Swift, so call them by name. Spell-check underlines stay on.
    private static func disableSmartSubstitutions(_ view: WKWebView) {
        typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
        for name in ["setAutomaticDashSubstitutionEnabled:", "setAutomaticQuoteSubstitutionEnabled:",
                     "setAutomaticTextReplacementEnabled:", "setAutomaticSpellingCorrectionEnabled:"] {
            let selector = Selector(name)
            guard view.responds(to: selector) else { continue }
            unsafeBitCast(view.method(for: selector), to: Setter.self)(view, selector, false)
        }
    }

    // MARK: Theme, load, reload

    func setDark(_ value: Bool) {
        guard value != dark else { return }
        dark = value
        guard loaded else { return }
        js("leaf.setTheme(dark)", ["dark": dark])
    }

    private func js(_ code: String, _ args: [String: Any] = [:], done: ((Any?) -> Void)? = nil) {
        webView.callAsyncJavaScript(code, arguments: args, in: nil, in: .page) { result in
            switch result {
            case .success(let value): done?(value)
            case .failure(let error):
                NSLog("Leaf JS error in \(code): \(error)")
                done?(nil)
            }
        }
    }

    /// Live reload: the file changed on disk (an editor or agent saved it). If there are
    /// unsaved edits here, they win: the disk version is not loaded over them.
    private func reloadFromDisk() {
        guard loaded, let fileURL, let data = try? Data(contentsOf: fileURL) else { return }
        let new = String(decoding: data, as: UTF8.self)
        guard new != diskText else { return }
        guard !isDirty else { return }
        diskText = new
        js("leaf.reload(text)", ["text": new])
    }

    // MARK: Commands

    func run(_ command: String) { js("leaf.\(command)()") }

    /// ⌘S: write the editor's text to the file (atomically).
    func save(then done: ((Bool) -> Void)? = nil) {
        guard let fileURL else { done?(false); return }
        js("return leaf.getText()") { [weak self] value in
            guard let self, let text = value as? String else { done?(false); return }
            do {
                try Data(text.utf8).write(to: fileURL, options: .atomic)
                self.diskText = text // so the watcher's change event is a no-op
                self.js("leaf.markSaved(text)", ["text": text])
                self.setDirty(false)
                done?(true)
            } catch {
                let alert = NSAlert(error: error)
                if let w = self.webView.window { alert.beginSheetModal(for: w) } else { alert.runModal() }
                done?(false)
            }
        }
    }

    private func setDirty(_ dirty: Bool) {
        model?.dirty = dirty
        webView.window?.isDocumentEdited = dirty // native dot in the close button
    }

    // MARK: Closing with unsaved changes (called by DocumentWindow)

    /// Asks Save / Don't Save / Cancel. Calls back with true when it's OK to close.
    func confirmClose(done: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = "Save changes to \u{201C}\(fileURL?.lastPathComponent ?? "this file")\u{201D}?"
        alert.informativeText = "Your changes will be lost if you don't save them."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Don't Save")
        let handle: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self else { return done(true) }
            switch response {
            case .alertFirstButtonReturn: self.save { done($0) }
            case .alertThirdButtonReturn: self.setDirty(false); done(true)
            default: done(false)
            }
        }
        if let w = webView.window { alert.beginSheetModal(for: w, completionHandler: handle) } else { handle(alert.runModal()) }
    }

    // MARK: WKScriptMessageHandler

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "dirty":
            setDirty(body["dirty"] as? Bool ?? false)
        case "open":
            guard let s = body["url"] as? String, let url = URL(string: s) else { return }
            open(url)
        default: break
        }
    }

    private func open(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        if url.isFileURL, ["md", "markdown", "mdown", "mkd", "mkdn"].contains(ext) {
            // Links to other notes open in Leaf.
            NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, _ in }
        } else if ["http", "https", "mailto", "file"].contains(url.scheme?.lowercased() ?? "") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded = true
        let base = fileURL?.deletingLastPathComponent().absoluteString ?? ""
        js("leaf.load(text, base, dark)", ["text": diskText, "base": base, "dark": dark]) { [weak self] _ in
            self?.onRendered?()
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        // Only our own page may load in the view; links are handled by the editor (see "open").
        decisionHandler(action.request.url == pageURL ? .allow : .cancel)
    }
}

/// Avoids the retain cycle WKUserContentController would otherwise create.
private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ target: WKScriptMessageHandler) { self.target = target }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        target?.userContentController(c, didReceive: m)
    }
}

/// Watches one file. Editors often save by replacing the file (delete + rename),
/// so on those events the watch is re-armed on the new file.
final class FileWatcher {
    private let url: URL
    private let onChange: @MainActor () -> Void
    private var source: DispatchSourceFileSystemObject?

    init(url: URL, onChange: @escaping @MainActor () -> Void) {
        self.url = url
        self.onChange = onChange
        arm()
    }

    deinit { source?.cancel() }

    private func arm() {
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else {
            // File briefly missing mid-save: try again shortly.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.arm() }
            return
        }
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename], queue: .main)
        src.setEventHandler { [weak self] in
            guard let self, let s = self.source else { return }
            if s.data.contains(.delete) || s.data.contains(.rename) {
                s.cancel()
                self.source = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.arm() }
            }
            // Small delay so we read the finished file, not a half-written one.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                MainActor.assumeIsolated { self?.onChange() }
            }
        }
        src.setCancelHandler { close(fd) }
        source = src
        src.resume()
        // Catch any change made while the watch was being re-armed.
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.onChange() } }
    }
}
