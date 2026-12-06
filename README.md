# Leaf

A small, fast Markdown editor for macOS. Files open looking rendered; click into a line
to edit it and its Markdown shows just there. Paper (light) and Night (dark) follow the
system, with a toggle.

- **⌘S** saves. Nothing else ever writes your file (no autosave, no reformatting).
  A dot by the filename means unsaved changes; closing or quitting asks first.
- **Live reload**: when another app or agent changes the file and you have no unsaved
  edits, the window updates. If you do have unsaved edits, yours are kept.
- **⇧⌘D** toggles Paper / Night until the system next switches appearance.
- **⌘F** find, **⌘B / ⌘I** bold / italic, click a checkbox to tick it,
  click a link to open it (⌘-click while editing that line).
- Leaf menu → **Make Leaf the Default Markdown App**.

## Build

Needs only the Xcode Command Line Tools (`xcode-select --install`).

```sh
./build.sh            # → build/Leaf.app
./build.sh install    # also copies it to ~/Applications
```

The editor page is CodeMirror, bundled into `Resources/web/editor.js`. After changing
`editor-src/main.js`, rebuild it with `cd editor-src && npm install && npm run build`.

Check rendering without a window:
`build/Leaf.app/Contents/MacOS/Leaf --snapshot file.md out.png light|dark`

## Layout

- `Sources/Leaf/LeafApp.swift`: menus, windows, open/quit handling
- `Sources/Leaf/MarkdownWebView.swift`: web view bridge, saving, file watching
- `Sources/Leaf/ReaderView.swift`, `Theme.swift`: window chrome and Paper/Night
- `editor-src/main.js`: the in-place editor (live-preview decorations)
- `Resources/web/reader.css`: both themes
