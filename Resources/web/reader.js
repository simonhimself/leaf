// Called from Swift (MarkdownWebView.swift): render(md, base, dark) and setTheme(dark).
(() => {
  hljs.configure({ ignoreUnescapedHTML: true });
  const AUTO_DETECT_LIMIT = 20000; // skip language guessing on huge code blocks (slow)

  function slug(text, seen) {
    const base = text.toLowerCase().trim()
      .replace(/[^\p{L}\p{N}\s-]/gu, '').replace(/\s+/g, '-') || 'section';
    let id = base, n = 1;
    while (seen.has(id)) id = `${base}-${n++}`;
    seen.add(id);
    return id;
  }

  window.setTheme = (dark) => {
    document.documentElement.dataset.theme = dark ? 'dark' : 'light';
  };

  window.render = (md, base, dark) => {
    setTheme(dark);
    // <base> makes relative links and images resolve next to the .md file.
    let b = document.querySelector('base');
    if (!b) { b = document.createElement('base'); document.head.prepend(b); }
    if (base) b.href = base;

    const doc = document.getElementById('doc');
    const y = window.scrollY; // keep position on live reload
    md = md.replace(/^﻿/, '').replace(/^---\r?\n[\s\S]*?\r?\n---\r?\n/, ''); // hide YAML front matter
    doc.innerHTML = marked.parse(md, { gfm: true });

    const seen = new Set();
    doc.querySelectorAll('h1,h2,h3,h4,h5,h6').forEach(h => { if (!h.id) h.id = slug(h.textContent, seen); });
    doc.querySelectorAll('pre code').forEach(c => {
      const hasLang = /\blanguage-/.test(c.className);
      if (!hasLang && c.textContent.length > AUTO_DETECT_LIMIT) return;
      if (hasLang && !hljs.getLanguage(c.className.match(/language-(\S+)/)[1])) return;
      try { hljs.highlightElement(c); } catch (_) {}
    });
    doc.querySelectorAll('li > input[type=checkbox]').forEach(i => i.parentElement.classList.add('task'));
    doc.querySelectorAll('table').forEach(t => {
      const wrap = document.createElement('div'); wrap.className = 'table';
      t.replaceWith(wrap); wrap.appendChild(t);
    });
    window.scrollTo(0, y);
    setTimeout(() => document.documentElement.classList.add('ready'), 50);
  };

  // In-page links (#heading) scroll here instead of going to Swift.
  document.addEventListener('click', e => {
    const a = e.target.closest('a[href^="#"]');
    if (!a) return;
    e.preventDefault();
    const t = document.getElementById(decodeURIComponent(a.getAttribute('href').slice(1)));
    if (t) t.scrollIntoView({ behavior: 'smooth', block: 'start' });
  });
})();
