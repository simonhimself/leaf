import SwiftUI

/// Window background colours; must match --bg in Resources/web/reader.css.
enum Palette {
    static let paper = Color(red: 0xFB / 255, green: 0xFA / 255, blue: 0xF7 / 255)
    static let night = Color(red: 0x16 / 255, green: 0x17 / 255, blue: 0x1B / 255)

    /// Paper or Night, following the window's current appearance.
    static let nsColor = NSColor(name: "LeafBackground") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0x16 / 255, green: 0x17 / 255, blue: 0x1B / 255, alpha: 1)
            : NSColor(srgbRed: 0xFB / 255, green: 0xFA / 255, blue: 0xF7 / 255, alpha: 1)
    }
}

struct ReaderView: View {
    let initialText: String
    let fileURL: URL?
    let model: EditorModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        VStack(spacing: 0) {
            TitleStrip(title: fileURL?.lastPathComponent ?? "Untitled", dirty: model.dirty, dark: dark)
            MarkdownWebView(initialText: initialText, fileURL: fileURL, dark: dark, model: model)
        }
        .background(dark ? Palette.night : Palette.paper)
        .ignoresSafeArea(edges: .top)
        .animation(.easeInOut(duration: 0.25), value: dark)
    }
}

/// Replaces the hidden system title bar: filename centred next to the traffic lights
/// (with a dot while there are unsaved changes), a faint night-mode button on the right,
/// and the whole strip drags the window.
private struct TitleStrip: View {
    let title: String
    let dirty: Bool
    let dark: Bool
    @State private var hovering = false

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear
                .contentShape(Rectangle())
                .gesture(WindowDragGesture())
                .onTapGesture(count: 2) { NSApp.keyWindow?.performZoom(nil) }

            Text(dirty ? "\(title)  \u{2022}" : title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(dark ? Color(white: 0.48) : Color(red: 0.54, green: 0.53, blue: 0.50))
                .lineLimit(1)
                .padding(.horizontal, 90)
                .padding(.top, 7)
                .allowsHitTesting(false)

            HStack {
                Spacer()
                Button { Theme.shared.toggle() } label: {
                    Image(systemName: dark ? "sun.max" : "moon")
                        .font(.system(size: 12.5, weight: .medium))
                        .frame(width: 26, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(dark ? Color(white: 0.6) : Color(red: 0.45, green: 0.44, blue: 0.41))
                .opacity(hovering ? 1 : 0.45)
                .help(dark ? "Paper (⇧⌘D)" : "Night (⇧⌘D)")
                .padding(.top, 4)
                .padding(.trailing, 10)
            }
        }
        .frame(height: 34)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
    }
}
