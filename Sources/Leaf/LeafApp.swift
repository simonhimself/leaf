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

struct LeafApp: App {
    var body: some Scene {
        // Viewing-only document app: Finder double-click, Open Recent and multiple windows come for free.
        DocumentGroup(viewing: MarkdownDocument.self) { file in
            ReaderView(initialText: file.document.text, fileURL: file.fileURL)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 780, height: 920)
        .commands {
            CommandGroup(after: .toolbar) {
                Button("Toggle Night Mode") { Theme.shared.toggle() }
                    .keyboardShortcut("d", modifiers: [.command, .shift])
            }
            CommandGroup(after: .appInfo) {
                Button("Make Leaf the Default Markdown App") { DefaultApp.makeDefault() }
            }
        }
    }
}

extension UTType {
    /// The system's Markdown type (.md, .markdown, …). Also declared in Info.plist as a fallback.
    static let markdown = UTType(importedAs: "net.daringfireball.markdown")
}

struct MarkdownDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.markdown] }
    var text: String

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        text = String(decoding: data, as: UTF8.self)
    }

    // Required by FileDocument; never called because the app only views files.
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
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
