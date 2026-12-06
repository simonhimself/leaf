import AppKit
import SwiftUI
import WebKit

/// Renders Markdown with the system WebKit (not a bundled browser, so it opens instantly).
/// The page (Resources/web/reader.html) is loaded once; Swift then pushes the text and
/// theme into it with `render(...)` / `setTheme(...)`.
struct MarkdownWebView: NSViewRepresentable {
    let initialText: String
    let fileURL: URL?
    let dark: Bool

    func makeCoordinator() -> WebCoordinator {
        WebCoordinator(text: initialText, fileURL: fileURL, dark: dark, watch: true)
    }

    func makeNSView(context: Context) -> WKWebView { context.coordinator.webView }

    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.setDark(dark)
    }
}

@MainActor
final class WebCoordinator: NSObject, WKNavigationDelegate {
    let webView: WKWebView
    private var text: String
    private let fileURL: URL?
    private var dark: Bool
    private var loaded = false
    private var watcher: FileWatcher?
    private let pageURL: URL
    /// Called after each render (used by snapshot mode).
    var onRendered: (() -> Void)?

    init(text: String, fileURL: URL?, dark: Bool, watch: Bool) {
        self.text = text
        self.fileURL = fileURL
        self.dark = dark
        guard let page = Bundle.main.url(forResource: "reader", withExtension: "html", subdirectory: "web") else {
            fatalError("reader.html missing from the app bundle; build with ./build.sh")
        }
        pageURL = page

        let config = WKWebViewConfiguration()
        config.suppressesIncrementalRendering = true
        webView = WKWebView(frame: .zero, configuration: config)
        webView.setValue(false, forKey: "drawsBackground") // no white flash; SwiftUI paints behind
        webView.allowsMagnification = true // pinch / ⌘+ to zoom text
        super.init()
        webView.navigationDelegate = self
        // Read access to "/" lets relative images (./img.png) next to the .md file load.
        webView.loadFileURL(page, allowingReadAccessTo: URL(fileURLWithPath: "/"))

        if watch, let fileURL {
            watcher = FileWatcher(url: fileURL) { [weak self] in self?.reloadFromDisk() }
        }
    }

    func setDark(_ value: Bool) {
        guard value != dark else { return }
        dark = value
        guard loaded else { return }
        webView.callAsyncJavaScript("setTheme(dark)", arguments: ["dark": dark], in: nil, in: .page)
    }

    private func render() {
        guard loaded else { return }
        let base = fileURL?.deletingLastPathComponent().absoluteString ?? ""
        webView.callAsyncJavaScript(
            "render(md, base, dark)",
            arguments: ["md": text, "base": base, "dark": dark],
            in: nil, in: .page
        ) { [weak self] _ in self?.onRendered?() }
    }

    /// Live reload: called when the file changes on disk (an editor or agent saved it).
    private func reloadFromDisk() {
        guard let fileURL, let data = try? Data(contentsOf: fileURL) else { return }
        let new = String(decoding: data, as: UTF8.self)
        guard new != text else { return }
        text = new
        render()
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded = true
        render()
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { return decisionHandler(.cancel) }
        // Only our own page may load in the view; every clicked link goes elsewhere.
        if action.navigationType != .linkActivated {
            return decisionHandler(url == pageURL ? .allow : .cancel)
        }
        decisionHandler(.cancel)
        let ext = url.pathExtension.lowercased()
        if url.isFileURL, ["md", "markdown", "mdown", "mkd", "mkdn"].contains(ext) {
            // Links to other notes open in Leaf.
            NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, _ in }
        } else {
            NSWorkspace.shared.open(url)
        }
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
            let replaced = s.data.contains(.delete) || s.data.contains(.rename)
            if replaced {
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
        if source != nil { DispatchQueue.main.async { MainActor.assumeIsolated { self.onChange() } } }
    }
}
