<p align="center">
  <img src="docs/assets/icon.png" alt="Leaf app icon: a smiling green leaf on a paper-coloured tile" width="128">
</p>

<h1 align="center">Leaf</h1>

<p align="center">
  <b>A small, fast Markdown editor for macOS.</b><br>
  Files open looking like a finished page; click into a line to edit it,<br>
  and the Markdown appears only there.
</p>

<p align="center">
  <a href="https://github.com/simonhimself/leaf/releases/latest"><b>Download Leaf for Mac →</b></a><br>
  <sub>macOS 15 or later · Apple silicon and Intel · free and open source (MIT)</sub>
</p>

![Leaf in its light Paper theme, showing a rendered note with headings, a quote, a checklist, a table and a code block](docs/assets/paper.png)

![Leaf in its dark Night theme while editing: the paragraph being edited shows its Markdown symbols, the rest stays rendered](docs/assets/night-editing.png)

*Real screenshots of Leaf with the bundled [`docs/sample.md`](docs/sample.md). Top: Paper.
Bottom: Night, with the cursor in the first paragraph.*

## Read and edit Markdown without opening an IDE

- **Open instantly, read comfortably.** Double-click a `.md` file and it opens as a clean
  page: serif Paper in light mode and a focused Night theme in dark mode.
- **Edit in place, without surprises.** Click any line to edit its Markdown. Leaf never
  rewrites or reformats your file: saving with ⌘S changes only what you typed, and
  macOS smart quotes and dashes are turned off so `---` and `"` stay as they are.
- **Keep up with other tools.** When an agent, script or another editor changes the
  file, the window updates by itself, unless you have unsaved edits of your own.

## Install

### Download

1. Download `Leaf-<version>.zip` from the
   [latest release](https://github.com/simonhimself/leaf/releases/latest) and unzip it.
2. Move `Leaf.app` to your Applications folder.
3. Open it. Leaf isn't notarized by Apple, so the first time macOS says it can't
   check the app. Click **Done**, then go to **System Settings → Privacy & Security**,
   scroll down and click **Open Anyway** next to the message about Leaf.

If you'd rather skip that step, you can clear the download flag in Terminal instead:
`xattr -dr com.apple.quarantine /Applications/Leaf.app`.

### Build from source

You need the Xcode Command Line Tools (`xcode-select --install`); the full Xcode app
isn't required.

```sh
git clone https://github.com/simonhimself/leaf.git
cd leaf
./build.sh install
```

This builds `build/Leaf.app` and copies it to `~/Applications/Leaf.app`. To open
Markdown files with Leaf on double-click, choose **Leaf → Make Leaf the Default
Markdown App** (macOS asks you to confirm), or use Finder's **Get Info → Open with →
Change All…**.

## How to use it

1. Open a `.md` file: double-click it in Finder, drag it onto the Dock icon, or use
   **File → Open** (⌘O). Launched on its own, Leaf shows the Open panel.
2. Click into any line to edit it. Markdown symbols (`#`, `**`, link addresses) show on
   that line and hide again when you move away.
3. Press **⌘S** to save. A dot next to the filename means there are unsaved changes;
   closing the window or quitting asks before discarding them.

| Shortcut | Action |
|----------|--------|
| ⌘S | Save |
| ⌘E | Switch between the rendered page and plain Markdown |
| ⌃Tab or ⇧⌘] / ⌃⇧Tab or ⇧⌘[ | Next / previous open file |
| ⌘W | Close the current file |
| ⌘Z / ⇧⌘Z | Undo / redo |
| ⌘F | Find and replace |
| ⌘B / ⌘I | Bold / italic |
| ⇧⌘D | Switch between Paper and Night |
| ⌘+ / ⌘– / ⌘0 | Bigger / smaller / actual text size |

Open several files and they share one window, listed in a sidebar on the left
(it appears once a second file is open). A dot in the sidebar marks unsaved changes.
The `</>` button at the top right (⌘E) shows the whole file as plain Markdown.

Click a checkbox to tick it. Click a link to open it (⌘-click while you're editing
that line). Links to other `.md` files open in Leaf.

Paper and Night follow the system appearance. The moon/sun button (or ⇧⌘D) overrides
it until macOS next switches between light and dark.

### Faster opening

Choose **Leaf → Stay Ready in the Background** (off by default) if you open files often.
Leaf then lives in the menu bar instead of the Dock: ⌘Q closes your files, but Leaf keeps
waiting so the next file opens much faster: about 0.13 s instead of 0.7 s on an M1 Pro. It also starts
quietly at login, and uses roughly 55 MB plus small WebKit helpers while it waits.
The leaf icon lists open and recent files, turns this off again, and quits completely
(also ⌥⌘Q). Without a Dock icon, macOS doesn't show Leaf in ⌘Tab or display its
File and Edit menus; the keyboard shortcuts still work.

## How it works

```mermaid
flowchart LR
    File[".md file on disk"] -->|read, watch| Swift["Swift app<br/>windows, menus, saving"]
    Swift -->|text, theme| Page["WebKit page<br/>CodeMirror editor"]
    Page -->|unsaved state, link clicks| Swift
    Swift -->|"⌘S: atomic write"| File
```

Leaf is an AppKit app with SwiftUI views. Open files share one plain `NSWindow`; each file
keeps its own system WebKit view (so switching keeps scroll position and undo history), which runs a [CodeMirror 6](https://codemirror.net) editor bundled
into the app. Nothing is downloaded at runtime.

A few decisions shape how it behaves:

- **The text is the only source of truth.** Rendering is done with editor decorations
  that hide Markdown symbols and style what's around them. The document is never
  converted to another format and back, so files keep their exact bytes.
- **Only ⌘S writes the file.** Leaf deliberately doesn't use `NSDocument`, whose
  autosave and conflict dialogs would write or prompt on their own. Saves are atomic.
- **Live reload respects your edits.** A file watcher handles editors that save by
  replacing the file. Changes on disk are applied as a minimal edit, so your scroll
  position stays put, and they're skipped while you have unsaved changes.
- **Documents can't run code.** A content security policy blocks scripts embedded in
  Markdown and any network requests from the page. Remote images (such as README
  badges) still load.

## Develop

```sh
./build.sh                               # build/Leaf.app
./build.sh release                       # universal app, zipped for a GitHub release
cd editor-src && npm install && npm run build   # after editing editor-src/main.js
```

`build.sh` uses SwiftPM, wraps the binary into an app bundle and signs it ad hoc.
The editor needs Node.js only when you change `editor-src/`; the built
`Resources/web/editor.js` is committed.

To check rendering without opening a window, render a file to PNG:

```sh
build/Leaf.app/Contents/MacOS/Leaf --snapshot docs/sample.md /tmp/sample.png light
```

There is no automated test suite yet; changes are checked with snapshots and by hand.

| Path | What's there |
|------|--------------|
| `Sources/Leaf/LeafApp.swift` | Startup, the window and its list of open files, quit check |
| `Sources/Leaf/MainMenu.swift` | The menu bar |
| `Sources/Leaf/StayReady.swift` | Waiting in the background after ⌘Q |
| `Sources/Leaf/StatusItem.swift` | The menu bar icon |
| `Sources/Leaf/LaunchTiming.swift` | Launch timeline, written when `LEAF_TIMING` is set |
| `Sources/Leaf/MarkdownWebView.swift` | WebKit bridge, saving, file watching |
| `Sources/Leaf/ReaderView.swift`, `Theme.swift` | Sidebar, title strip, Paper / Night switching |
| `editor-src/main.js` | The in-place editor (live-preview decorations) |
| `Resources/web/reader.css` | Both themes |

## Limitations

- **macOS only**, version 15 or later. Releases aren't notarized by Apple, so the
  first launch needs **Open Anyway** (see [Install](#install)).
- **Saving can overwrite outside changes.** If another tool changes a file while you
  have unsaved edits, ⌘S keeps your version. Leaf doesn't merge or warn yet.
- **The live preview covers common Markdown and GitHub extensions:** headings,
  emphasis, links, images, lists, task lists, quotes, tables, code blocks. Raw HTML
  is shown as text, and footnotes and math aren't rendered.
- **Files are read and written as UTF-8.**

## Credits

The editor is built on [CodeMirror](https://codemirror.net) and
[Lezer](https://lezer.codemirror.net); tables are rendered with
[marked](https://marked.js.org). See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## License

[MIT](LICENSE). Bundled third-party code keeps its own licenses, listed in
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
