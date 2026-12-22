// Leaf's in-place Markdown editor ("live preview", like Obsidian or Typora).
//
// The .md text is the only source of truth: we never convert it to another format and back,
// so saving changes only the characters you typed. Rendering is done with CodeMirror
// decorations: Markdown symbols are hidden and replaced with styling everywhere except on
// the line(s) holding the cursor, where the raw text shows so it can be edited.
//
// Built into Resources/web/editor.js with `npm run build`. Swift talks to it through
// window.leaf (see the bottom of this file) and the "leaf" message handler.

import { EditorState, StateField, StateEffect, Transaction, Compartment } from '@codemirror/state';
import { EditorView, Decoration, WidgetType, keymap, layer, RectangleMarker } from '@codemirror/view';
import {
  syntaxTree, ensureSyntaxTree, syntaxHighlighting, HighlightStyle,
  LanguageDescription, LanguageSupport, StreamLanguage, indentUnit,
} from '@codemirror/language';
import { markdown, markdownLanguage } from '@codemirror/lang-markdown';
import { history, defaultKeymap, historyKeymap, indentWithTab, undo, redo } from '@codemirror/commands';
import { search, searchKeymap, openSearchPanel } from '@codemirror/search';
import { tags as t } from '@lezer/highlight';
import { javascript } from '@codemirror/lang-javascript';
import { python } from '@codemirror/lang-python';
import { json } from '@codemirror/lang-json';
import { css } from '@codemirror/lang-css';
import { html } from '@codemirror/lang-html';
import { rust } from '@codemirror/lang-rust';
import { sql } from '@codemirror/lang-sql';
import { yaml } from '@codemirror/lang-yaml';
import { go } from '@codemirror/lang-go';
import { shell } from '@codemirror/legacy-modes/mode/shell';
import { swift } from '@codemirror/legacy-modes/mode/swift';
import { toml } from '@codemirror/legacy-modes/mode/toml';
import { ruby } from '@codemirror/legacy-modes/mode/ruby';
import { marked } from 'marked';

// ---------- Code block languages (bundled, no network) ----------

const legacy = (mode) => new LanguageSupport(StreamLanguage.define(mode));
const lang = (name, alias, support) => LanguageDescription.of({ name, alias, support });
const codeLanguages = [
  lang('javascript', ['js', 'jsx', 'mjs', 'cjs', 'node'], javascript({ jsx: true })),
  lang('typescript', ['ts', 'tsx'], javascript({ jsx: true, typescript: true })),
  lang('python', ['py'], python()),
  lang('json', ['jsonc', 'json5'], json()),
  lang('css', ['scss'], css()),
  lang('html', ['xml', 'svg', 'vue'], html()),
  lang('rust', ['rs'], rust()),
  lang('sql', ['postgres', 'sqlite', 'mysql'], sql()),
  lang('yaml', ['yml'], yaml()),
  lang('go', ['golang'], go()),
  lang('shell', ['sh', 'bash', 'zsh', 'console', 'shellscript'], legacy(shell)),
  lang('swift', [], legacy(swift)),
  lang('toml', [], legacy(toml)),
  lang('ruby', ['rb'], legacy(ruby)),
];

// Token colours come from CSS variables in reader.css (Paper / Night).
const highlight = HighlightStyle.define([
  { tag: t.heading, class: 'md-heading' },
  { tag: t.strong, class: 'md-strong' },
  { tag: t.emphasis, class: 'md-em' },
  { tag: t.strikethrough, class: 'md-strike' },
  { tag: [t.link, t.url], class: 'md-url' },
  { tag: t.monospace, class: 'md-mono' },
  { tag: [t.processingInstruction, t.contentSeparator], class: 'md-mark' },
  { tag: [t.keyword, t.controlKeyword, t.operatorKeyword, t.modifier, t.definitionKeyword, t.moduleKeyword], class: 'tok-kw' },
  { tag: [t.string, t.special(t.string), t.regexp, t.character], class: 'tok-str' },
  { tag: [t.number, t.bool, t.null, t.atom], class: 'tok-num' },
  { tag: [t.comment, t.lineComment, t.blockComment, t.docComment], class: 'tok-com' },
  { tag: [t.function(t.variableName), t.function(t.propertyName), t.macroName], class: 'tok-fn' },
  { tag: [t.typeName, t.className, t.namespace, t.standard(t.variableName)], class: 'tok-type' },
  { tag: [t.propertyName, t.attributeName, t.tagName, t.labelName], class: 'tok-attr' },
  { tag: t.meta, class: 'tok-com' },
]);

// ---------- Widgets (what hidden Markdown is replaced with) ----------

class BulletWidget extends WidgetType {
  eq() { return true; }
  toDOM() { const s = document.createElement('span'); s.className = 'md-bullet'; s.textContent = '•'; return s; }
}

class CheckboxWidget extends WidgetType {
  constructor(checked, pos) { super(); this.checked = checked; this.pos = pos; }
  eq(o) { return o.checked === this.checked && o.pos === this.pos; }
  toDOM(view) {
    const box = document.createElement('input');
    box.type = 'checkbox';
    box.className = 'md-check';
    box.checked = this.checked;
    box.addEventListener('mousedown', (e) => e.preventDefault());
    box.addEventListener('click', (e) => {
      e.preventDefault();
      // Toggle the "[ ]" / "[x]" in the text itself.
      view.dispatch({ changes: { from: this.pos + 1, to: this.pos + 2, insert: this.checked ? ' ' : 'x' } });
    });
    return box;
  }
  ignoreEvent() { return true; }
}

class RuleWidget extends WidgetType {
  eq() { return true; }
  toDOM() { const d = document.createElement('div'); d.className = 'md-hr'; return d; }
}

class ImageWidget extends WidgetType {
  constructor(src, alt) { super(); this.src = src; this.alt = alt; }
  eq(o) { return o.src === this.src && o.alt === this.alt; }
  toDOM() {
    const img = document.createElement('img');
    img.className = 'md-img';
    img.src = this.src; // relative paths resolve next to the .md file via <base>
    img.alt = this.alt;
    return img;
  }
}

/** A whole GFM table, shown rendered until you click into it. */
class TableWidget extends WidgetType {
  constructor(source, from) { super(); this.source = source; this.from = from; }
  eq(o) { return o.source === this.source && o.from === this.from; }
  toDOM(view) {
    const wrap = document.createElement('div');
    wrap.className = 'table md-table';
    wrap.innerHTML = marked.parse(this.source, { gfm: true });
    wrap.addEventListener('mousedown', (e) => {
      if (e.target.closest('a')) return;
      e.preventDefault();
      view.dispatch({ selection: { anchor: this.from } });
      view.focus();
    });
    return wrap;
  }
  ignoreEvent() { return true; }
}

// ---------- Live preview decorations ----------

const setFocus = StateEffect.define();
const focusField = StateField.define({
  create: () => false,
  update(v, tr) { for (const e of tr.effects) if (e.is(setFocus)) v = e.value; return v; },
});

const hide = Decoration.replace({});
const lineClass = (cls) => Decoration.line({ class: cls });
const FRONT_MATTER = /^---\r?\n[\s\S]*?\r?\n---[ \t]*(\r?\n|$)/;

function buildDecorations(state) {
  const doc = state.doc;
  const focused = state.field(focusField);
  const sel = state.selection.ranges;
  const out = [];
  const add = (from, to, deco) => out.push(deco.range(from, to));

  // "Active" = the cursor/selection touches one of the lines of [from, to]: show raw text there.
  const active = (from, to) => {
    if (!focused) return false;
    const a = doc.lineAt(from).from, b = doc.lineAt(to).to;
    return sel.some((r) => r.from <= b && r.to >= a);
  };
  const eachLine = (from, to, fn) => {
    for (let pos = from; pos <= to;) {
      const line = doc.lineAt(pos);
      fn(line);
      pos = line.to + 1;
    }
  };
  // Hide a mark plus one following space (e.g. "# " or "> ").
  const hideMark = (from, to) => {
    const end = to < doc.length && doc.sliceString(to, to + 1) === ' ' ? to + 1 : to;
    if (end > from) add(from, end, hide);
  };

  // YAML front matter: show as a quiet, small block; skip everything else inside it.
  let skipTo = -1;
  const fm = FRONT_MATTER.exec(doc.sliceString(0, Math.min(doc.length, 20000)));
  if (fm) {
    skipTo = fm[0].length;
    eachLine(0, Math.max(0, skipTo - 1), (l) => add(l.from, l.from, lineClass('md-frontmatter')));
  }

  // Blank lines between blocks are shorter when not being edited (closer to rendered spacing).
  for (let i = 1; i <= doc.lines; i++) {
    const l = doc.line(i);
    if (l.length === 0 && l.from >= skipTo && !active(l.from, l.to)) add(l.from, l.from, lineClass('md-blank'));
  }

  const tree = ensureSyntaxTree(state, doc.length, 200) || syntaxTree(state);
  tree.iterate({
    enter(node) {
      const { from, to, name } = node;
      if (to <= skipTo) return false;

      if (/^ATXHeading(\d)$/.test(name) || /^SetextHeading(\d)$/.test(name)) {
        const level = name.match(/\d$/)[0];
        add(doc.lineAt(from).from, doc.lineAt(from).from, lineClass(`md-h md-h${level}`));
        if (!active(from, to)) {
          const n = node.node;
          for (let c = n.firstChild; c; c = c.nextSibling) {
            if (c.name !== 'HeaderMark') continue;
            if (name.startsWith('Setext')) add(doc.lineAt(c.from).from, doc.lineAt(c.from).from, lineClass('md-setext-rule'));
            else if (c.from === from) hideMark(c.from, c.to);
            else add(c.from - (doc.sliceString(c.from - 1, c.from) === ' ' ? 1 : 0), c.to, hide); // closing ###
          }
        }
        return;
      }

      switch (name) {
        case 'EmphasisMark':
        case 'StrikethroughMark':
          if (!active(from, to)) add(from, to, hide);
          return;
        case 'Escape':
          if (!active(from, to)) add(from, from + 1, hide);
          return;
        case 'InlineCode':
          add(from, to, Decoration.mark({ class: 'md-code' }));
          return;
        case 'CodeMark': {
          const parent = node.node.parent;
          if (parent && parent.name === 'InlineCode' && !active(from, to)) add(from, to, hide);
          return;
        }
        case 'Blockquote': {
          eachLine(from, to, (l) => add(l.from, l.from, lineClass('md-quote')));
          return;
        }
        case 'QuoteMark':
          if (!active(from, to)) hideMark(from, to);
          return;
        case 'ListMark': {
          const item = node.node.parent;
          const list = item && item.parent;
          const next = node.node.nextSibling;
          const isTask = next && next.name === 'Task';
          const line = doc.lineAt(from);
          // Hanging indent: wrapped lines of an item line up with its text, not the bullet.
          let depth = 0;
          for (let p = list; p; p = p.parent) if (p.name === 'BulletList' || p.name === 'OrderedList') depth++;
          add(line.from, line.from, Decoration.line({
            class: 'md-li' + (isTask ? ' md-li-task' : ''),
            attributes: { style: `--depth:${depth - 1}` },
          }));
          if (active(from, to)) { add(from, to, Decoration.mark({ class: 'md-listmark' })); return; }
          if (from > line.from) add(line.from, from, hide); // leading indentation; padding does it instead
          if (isTask) { hideMark(from, to); return; }
          const after = to < line.to && doc.sliceString(to, to + 1) === ' ' ? to + 1 : to;
          if (list && list.name === 'BulletList') add(from, after, Decoration.replace({ widget: new BulletWidget() }));
          else { add(from, to, Decoration.mark({ class: 'md-listmark md-olmark' })); if (after > to) add(to, after, hide); }
          return;
        }
        case 'TaskMarker': {
          const checked = /x/i.test(doc.sliceString(from, to));
          if (!active(from, to)) {
            const end = to < doc.lineAt(to).to && doc.sliceString(to, to + 1) === ' ' ? to + 1 : to;
            add(from, end, Decoration.replace({ widget: new CheckboxWidget(checked, from) }));
          }
          if (checked) {
            const line = doc.lineAt(from);
            if (to + 1 < line.to) add(to + 1, line.to, Decoration.mark({ class: 'md-done' }));
          }
          return;
        }
        case 'FencedCode':
        case 'CodeBlock': {
          const isActive = active(from, to);
          const first = doc.lineAt(from).number, last = doc.lineAt(to).number;
          for (let i = first; i <= last; i++) {
            const l = doc.line(i);
            let cls = 'md-codeblock';
            if (i === first) cls += ' md-code-first';
            if (i === last) cls += ' md-code-last';
            if (name === 'FencedCode' && !isActive && (i === first || i === last)) cls += ' md-fence';
            add(l.from, l.from, lineClass(cls));
          }
          if (name === 'FencedCode' && !isActive) {
            for (let c = node.node.firstChild; c; c = c.nextSibling) {
              if (c.name === 'CodeMark') add(c.from, c.to, hide);
              if (c.name === 'CodeInfo') add(c.from, c.to, Decoration.mark({ class: 'md-codeinfo' }));
            }
          }
          return false;
        }
        case 'HorizontalRule':
          if (!active(from, to)) add(from, to, Decoration.replace({ widget: new RuleWidget() }));
          return;
        case 'Table': {
          if (active(from, to)) {
            eachLine(from, to, (l) => add(l.from, l.from, lineClass('md-table-src')));
            return false;
          }
          const a = doc.lineAt(from).from, b = doc.lineAt(to).to;
          add(a, b, Decoration.replace({ widget: new TableWidget(doc.sliceString(a, b), a), block: true }));
          return false;
        }
        case 'Image': {
          if (active(from, to)) return false;
          const n = node.node;
          const url = n.getChild('URL');
          if (!url) return false;
          const text = doc.sliceString(from, to);
          const alt = (text.match(/^!\[([^\]]*)\]/) || [])[1] || '';
          add(from, to, Decoration.replace({ widget: new ImageWidget(doc.sliceString(url.from, url.to).replace(/^<|>$/g, ''), alt) }));
          return false;
        }
        case 'Link': {
          const n = node.node;
          const url = n.getChild('URL');
          const href = url ? doc.sliceString(url.from, url.to).replace(/^<|>$/g, '') : '';
          const marks = n.getChildren('LinkMark');
          if (!active(from, to) && marks.length >= 2 && href) {
            const closeLabel = marks[1]; // the "]"
            add(from, marks[0].to, hide);
            add(marks[0].to, closeLabel.from, Decoration.mark({ class: 'md-link', attributes: { 'data-href': href } }));
            add(closeLabel.from, to, hide);
          } else if (href) {
            add(from, to, Decoration.mark({ class: 'md-link md-link-raw', attributes: { 'data-href': href } }));
          }
          return;
        }
        case 'Autolink':
        case 'URL': {
          const parent = node.node.parent;
          if (name === 'URL' && parent && (parent.name === 'Link' || parent.name === 'Image' || parent.name === 'Autolink')) return;
          const href = doc.sliceString(from, to).replace(/^<|>$/g, '');
          add(from, to, Decoration.mark({ class: 'md-link', attributes: { 'data-href': href } }));
          return false;
        }
        case 'HTMLBlock':
        case 'HTMLTag':
        case 'Comment':
          add(from, to, Decoration.mark({ class: 'md-html' }));
          return;
      }
    },
  });

  return Decoration.set(out, true);
}

const livePreview = StateField.define({
  create: (state) => buildDecorations(state),
  update(deco, tr) {
    if (tr.docChanged || tr.selection || tr.effects.some((e) => e.is(setFocus)) ||
        syntaxTree(tr.state) !== syntaxTree(tr.startState)) {
      return buildDecorations(tr.state);
    }
    return deco.map(tr.changes);
  },
  provide: (f) => EditorView.decorations.from(f),
});

// ---------- Text cursor ----------

// WebKit stretches its own cursor over the space between lines, so with our roomy line
// spacing it towered over the text. Hide it (caret-color in reader.css) and draw one as tall
// as the text. CodeMirror's drawSelection would do this too, but it also replaces the
// selection highlight, which would then sit behind code block backgrounds.
// The class names give us CodeMirror's own cursor styles: shown only when focused, blinking.
const textCursor = layer({
  above: true,
  class: 'cm-cursorLayer',
  markers(v) {
    const range = v.state.selection.main;
    return range.empty ? RectangleMarker.forRange(v, 'cm-cursor cm-cursor-primary', range) : [];
  },
  update(u, dom) {
    // Restart the blink on every move, so the cursor stays visible while typing.
    if (u.transactions.some((tr) => tr.selection || tr.docChanged)) {
      dom.style.animationName = dom.style.animationName === 'cm-blink' ? 'cm-blink2' : 'cm-blink';
    }
    return u.docChanged || u.selectionSet || u.geometryChanged || u.viewportChanged;
  },
  mount(dom) { dom.style.animationDuration = '1200ms'; },
});

// ---------- Bridge to Swift ----------

const post = (msg) => window.webkit?.messageHandlers?.leaf?.postMessage(msg);

let view = null;
// Live preview can be switched off for a plain Markdown view (⌘E in the app).
const previewMode = new Compartment();
let saved = '';
let dirty = false;

function updateDirty() {
  const now = view.state.doc.length !== saved.length || view.state.doc.toString() !== saved;
  if (now !== dirty) { dirty = now; post({ type: 'dirty', dirty }); }
}

// Links: a click opens them when you're not editing that line; ⌘-click always does.
function linkClick(event, v) {
  const a = event.target.closest('[data-href]');
  if (!a) return false;
  const pos = v.posAtDOM(a);
  const line = v.state.doc.lineAt(pos);
  const editing = v.hasFocus && v.state.selection.ranges.some((r) => r.from <= line.to && r.to >= line.from);
  if (!event.metaKey && editing) return false;
  event.preventDefault();
  const href = a.getAttribute('data-href');
  if (href.startsWith('#')) {
    scrollToHeading(decodeURIComponent(href.slice(1)));
  } else {
    post({ type: 'open', url: new URL(href, document.baseURI).href });
  }
  return true;
}

function slug(s) {
  return s.toLowerCase().trim().replace(/[^\p{L}\p{N}\s-]/gu, '').replace(/\s+/g, '-');
}

function scrollToHeading(id) {
  const tree = syntaxTree(view.state);
  let target = null;
  tree.iterate({
    enter(n) {
      if (target !== null) return false;
      if (/Heading\d$/.test(n.name)) {
        const text = view.state.doc.sliceString(n.from, n.to).replace(/^#+\s*|\s*#*$/g, '').split('\n')[0];
        if (slug(text) === id) target = n.from;
      }
    },
  });
  if (target !== null) view.dispatch({ effects: EditorView.scrollIntoView(target, { y: 'start', yMargin: 24 }) });
}

function wrapWith(mark) {
  return (v) => {
    v.dispatch(v.state.changeByRange((range) => {
      const text = v.state.sliceDoc(range.from, range.to);
      if (text.startsWith(mark) && text.endsWith(mark) && text.length >= mark.length * 2) {
        const inner = text.slice(mark.length, text.length - mark.length);
        return { changes: { from: range.from, to: range.to, insert: inner }, range: { anchor: range.from, head: range.from + inner.length } };
      }
      return {
        changes: { from: range.from, to: range.to, insert: mark + text + mark },
        range: range.empty ? { anchor: range.from + mark.length } : { anchor: range.from, head: range.to + mark.length * 2 },
      };
    }));
    return true;
  };
}

function createEditor(text) {
  view = new EditorView({
    parent: document.getElementById('doc'),
    state: EditorState.create({
      doc: text,
      extensions: [
        focusField,
        EditorView.focusChangeEffect.of((_, focusing) => setFocus.of(focusing)),
        history(),
        search({ top: true }),
        markdown({ base: markdownLanguage, codeLanguages }),
        syntaxHighlighting(highlight),
        previewMode.of(livePreview),
        textCursor,
        indentUnit.of('  '),
        EditorView.lineWrapping,
        EditorView.contentAttributes.of({ spellcheck: 'true', autocorrect: 'off', autocapitalize: 'off' }),
        keymap.of([
          { key: 'Mod-b', run: wrapWith('**') },
          { key: 'Mod-i', run: wrapWith('*') },
          ...searchKeymap, ...historyKeymap, ...defaultKeymap, indentWithTab,
        ]),
        EditorView.domEventHandlers({ click: linkClick }),
        EditorView.updateListener.of((u) => { if (u.docChanged) updateDirty(); }),
      ],
    }),
  });
}

/** Replace the document with new text from disk, touching only the part that changed. */
function applyExternal(text) {
  const old = view.state.doc.toString();
  if (old === text) return;
  let start = 0;
  while (start < old.length && start < text.length && old[start] === text[start]) start++;
  let endOld = old.length, endNew = text.length;
  while (endOld > start && endNew > start && old[endOld - 1] === text[endNew - 1]) { endOld--; endNew--; }
  view.dispatch({
    changes: { from: start, to: endOld, insert: text.slice(start, endNew) },
    annotations: Transaction.addToHistory.of(false),
  });
}

function setBase(base) {
  if (!base) return;
  let b = document.querySelector('base');
  if (!b) { b = document.createElement('base'); document.head.prepend(b); }
  b.href = base;
}

window.leaf = {
  /** First load of a file. */
  load(text, base, dark) {
    leaf.setTheme(dark);
    setBase(base);
    saved = text;
    if (!view) createEditor(text); else applyExternal(text);
    dirty = false;
    setTimeout(() => document.documentElement.classList.add('ready'), 50);
  },
  /** The file changed on disk and there are no unsaved edits: show the new text. */
  reload(text) { saved = text; applyExternal(text); updateDirty(); },
  /** true: show the raw Markdown everywhere (no hidden symbols, monospace). */
  setSource(on) {
    document.documentElement.classList.toggle('source', on);
    view.dispatch({ effects: previewMode.reconfigure(on ? [] : livePreview) });
  },
  setTheme(dark) { document.documentElement.dataset.theme = dark ? 'dark' : 'light'; },
  getText() { return view.state.doc.toString(); },
  markSaved(text) { saved = text; updateDirty(); },
  undo() { undo(view); },
  redo() { redo(view); },
  find() { openSearchPanel(view); },
  focus() { view.focus(); },
};

// document.body doesn't exist yet when this script runs in <head>.
document.addEventListener('DOMContentLoaded', () => post({ type: 'ready' }));
