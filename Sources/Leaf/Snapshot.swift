import AppKit
import WebKit

/// Headless check: render a Markdown file with the real reader page and save a PNG.
/// Usage: Leaf.app/Contents/MacOS/Leaf --snapshot in.md out.png light|dark
enum Snapshot {
    @MainActor private static var keep: [AnyObject] = []

    static func run(input: String, output: String, dark: Bool) {
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            app.setActivationPolicy(.prohibited)
            let url = URL(fileURLWithPath: input)
            let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            let coordinator = WebCoordinator()
            coordinator.show(text: text, fileURL: url, dark: dark, watch: false)
            let width = Double(ProcessInfo.processInfo.environment["LEAF_SNAPSHOT_WIDTH"] ?? "") ?? 780
            let window = NSWindow(contentRect: NSRect(x: -20000, y: 0, width: width, height: 1100),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.backgroundColor = dark ? NSColor(red: 0x16 / 255, green: 0x17 / 255, blue: 0x1B / 255, alpha: 1)
                                          : NSColor(red: 0xFB / 255, green: 0xFA / 255, blue: 0xF7 / 255, alpha: 1)
            window.contentView = coordinator.webView
            window.orderFrontRegardless()
            keep = [coordinator, window]
            coordinator.onRendered = {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    coordinator.webView.takeSnapshot(with: nil) { image, error in
                        guard let image, let tiff = image.tiffRepresentation,
                              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
                            FileHandle.standardError.write(Data("snapshot failed: \(String(describing: error))\n".utf8))
                            exit(1)
                        }
                        try? png.write(to: URL(fileURLWithPath: output))
                        exit(0)
                    }
                }
            }
            app.run()
        }
    }
}
