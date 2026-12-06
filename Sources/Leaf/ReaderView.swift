import SwiftUI
import WebKit

/// Window background colours; must match --bg in Resources/web/reader.css.
enum Palette {
    static let paper = Color(red: 0xFB / 255, green: 0xFA / 255, blue: 0xF7 / 255)
    static let night = Color(red: 0x16 / 255, green: 0x17 / 255, blue: 0x1B / 255)
    /// Sidebar: one step darker than the page.
    static let paperSidebar = Color(red: 0xF2 / 255, green: 0xEF / 255, blue: 0xE8 / 255)
    static let nightSidebar = Color(red: 0x10 / 255, green: 0x11 / 255, blue: 0x14 / 255)

    /// Paper or Night, following the window's current appearance.
    static let nsColor = NSColor(name: "LeafBackground") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0x16 / 255, green: 0x17 / 255, blue: 0x1B / 255, alpha: 1)
            : NSColor(srgbRed: 0xFB / 255, green: 0xFA / 255, blue: 0xF7 / 255, alpha: 1)
    }
}

/// The whole window: a sidebar of open files (only when there are two or more)
/// and the selected file's editor.
struct LibraryView: View {
    let library: Library
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        HStack(spacing: 0) {
            if library.docs.count > 1 {
                Sidebar(library: library, dark: dark)
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
            VStack(spacing: 0) {
                TitleStrip(title: library.selected?.url.lastPathComponent ?? "",
                           dirty: library.selected?.model.dirty ?? false,
                           source: library.selected?.model.source ?? false,
                           toggleSource: { library.selected?.toggleSource() },
                           leftInset: library.docs.count > 1 ? 16 : 90, dark: dark)
                if let doc = library.selected {
                    EditorView(coordinator: doc.coordinator, dark: dark)
                        .id(doc.id) // swap in that file's own web view; each keeps its state
                        .transition(.identity) // swap instantly; a cross-fade flashes grey
                } else {
                    Spacer()
                }
            }
            .background(dark ? Palette.night : Palette.paper)
        }
        .ignoresSafeArea(edges: .top)
        .animation(.easeInOut(duration: 0.22), value: library.docs.count > 1)
        // Theme changes are instant, like other Mac apps (a fade passes through grey).
        // Every open file gets the new theme now, not only the visible one, so switching
        // files later never shows a stale theme.
        .onChange(of: dark) { _, isDark in
            library.docs.forEach { $0.coordinator.setDark(isDark) }
        }
    }
}

/// Shows an already-created editor web view (owned by its OpenDoc).
private struct EditorView: NSViewRepresentable {
    let coordinator: WebCoordinator
    let dark: Bool

    func makeNSView(context: Context) -> WKWebView { coordinator.webView }

    func updateNSView(_ view: WKWebView, context: Context) {
        coordinator.setDark(dark)
    }
}

private struct Sidebar: View {
    let library: Library
    let dark: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // Room for the traffic lights, and a place to drag the window.
            Color.clear
                .frame(height: 40)
                .contentShape(Rectangle())
                .gesture(WindowDragGesture())
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(library.docs) { doc in
                        SidebarRow(doc: doc, selected: doc.id == library.selectedID, dark: dark,
                                   select: { library.select(doc) },
                                   close: { library.close(doc) })
                    }
                }
                .padding(.horizontal, 8)
            }
            .scrollIndicators(.never)
        }
        .frame(width: 210)
        .background(dark ? Palette.nightSidebar : Palette.paperSidebar)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(dark ? Color.white.opacity(0.06) : Color.black.opacity(0.06))
                .frame(width: 1)
        }
    }
}

private struct SidebarRow: View {
    let doc: OpenDoc
    let selected: Bool
    let dark: Bool
    let select: () -> Void
    let close: () -> Void
    @State private var hovering = false

    private var ink: Color { dark ? Color(white: 0.86) : Color(red: 0.17, green: 0.16, blue: 0.15) }
    private var muted: Color { dark ? Color(white: 0.45) : Color(red: 0.54, green: 0.53, blue: 0.50) }
    private var accent: Color {
        dark ? Color(red: 0x7C / 255, green: 0x6C / 255, blue: 0xF0 / 255)
             : Color(red: 0xA2 / 255, green: 0x57 / 255, blue: 0x4A / 255)
    }

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(doc.url.deletingPathExtension().lastPathComponent)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? ink : ink.opacity(0.78))
                Text(doc.url.deletingLastPathComponent().lastPathComponent)
                    .font(.system(size: 10.5))
                    .foregroundStyle(muted)
            }
            .lineLimit(1)
            .truncationMode(.middle)
            Spacer(minLength: 0)
            // Fixed slot: unsaved dot, or a close button on hover.
            ZStack {
                if hovering {
                    Button(action: close) {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .frame(width: 18, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(muted)
                    .help("Close (⌘W)")
                } else if doc.model.dirty {
                    Circle().fill(accent).frame(width: 7, height: 7)
                        .help("Unsaved changes")
                }
            }
            .frame(width: 18, height: 18)
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 7)
                .fill(selected ? (dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06))
                               : hovering ? (dark ? Color.white.opacity(0.04) : Color.black.opacity(0.03)) : .clear)
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .onHover { hovering = $0 }
        .help(doc.url.path)
    }
}

/// Replaces the hidden system title bar: filename centred (with a dot while there are
/// unsaved changes), a faint night-mode button on the right, and the strip drags the window.
private struct TitleStrip: View {
    let title: String
    let dirty: Bool
    let source: Bool
    let toggleSource: () -> Void
    let leftInset: CGFloat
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
                .padding(.leading, leftInset)
                .padding(.trailing, 76)
                .padding(.top, 7)
                .allowsHitTesting(false)

            HStack(spacing: 2) {
                Spacer()
                ChromeButton(symbol: source ? "eye" : "chevron.left.forwardslash.chevron.right",
                             help: source ? "Show Rendered Page (⌘E)" : "Show Markdown (⌘E)",
                             active: source, hovering: hovering, dark: dark, action: toggleSource)
                ChromeButton(symbol: dark ? "sun.max" : "moon",
                             help: dark ? "Paper (⇧⌘D)" : "Night (⇧⌘D)",
                             active: false, hovering: hovering, dark: dark, action: { Theme.shared.toggle() })
            }
            .padding(.top, 4)
            .padding(.trailing, 10)
        }
        .frame(height: 34)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
    }
}

/// A faint icon button in the title strip; fully visible while the strip is hovered
/// (or while its mode is on, so you can see you're in it).
private struct ChromeButton: View {
    let symbol: String
    let help: String
    let active: Bool
    let hovering: Bool
    let dark: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .medium))
                .frame(width: 26, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(dark ? Color(white: 0.6) : Color(red: 0.45, green: 0.44, blue: 0.41))
        .opacity(hovering || active ? 1 : 0.45)
        .help(help)
    }
}
