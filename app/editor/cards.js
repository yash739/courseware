// Draws cards: Markdown with LaTeX maths. Raw HTML in a card is shown as text, never run.
import { Marked } from 'marked'
import katex from 'katex'
import 'katex/dist/katex.min.css'
import './cards.css'
const esc = s => s.replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c])
const tex = (s, displayMode) => katex.renderToString(s, { displayMode, throwOnError: false })
const pictures = window.notePictures || 'courseware-note://vault/'      // each platform serves the vault its own way
const local = u => /^(https?|data):/.test(u) ? u : pictures + u.split('/').map(x => encodeURIComponent(decodeURIComponent(x))).join('/')
const md = new Marked({
  breaks: true, renderer: { html: t => esc(t.text), image: t => `<img src="${esc(local(t.href))}" alt="${esc(t.text || '')}">`, link(t) { return `<a href="${esc(t.href)}">${this.parser.parseInline(t.tokens)}</a>` } },
  extensions: [
    { name: 'mathBlock', level: 'block', start: s => s.indexOf('$$'), tokenizer(s) { const m = /^\$\$([\s\S]+?)\$\$/.exec(s); if (m) return { type: 'mathBlock', raw: m[0], text: m[1].trim() } }, renderer: t => tex(t.text, true) },
    { name: 'mathInline', level: 'inline', start: s => s.indexOf('$'), tokenizer(s) { const m = /^\$\$([\s\S]+?)\$\$/.exec(s) || /^\$(?!\s)((?:\\.|[^$\n\\])+?)(?<!\s)\$(?!\d)/.exec(s); if (m) return { type: 'mathInline', raw: m[0], text: m[1] } }, renderer: t => tex(t.text, t.raw.startsWith('$$')) },
  ],
})
const html = s => md.parse(s || ''), line = s => md.parseInline(s || '')
const post = m => window.webkit?.messageHandlers?.cards?.postMessage(m)
let was = ''
const seen = new Set()                                    // a card only makes its entrance once, not on every keystroke in the filter
window.cards = { html, show(m) {
  document.getElementById('look').textContent = m.css || ''; document.body.className = m.mode
  if (m.mode === 'sheet') { document.body.innerHTML = m.items.map(c => `<section data-id="${esc(c.id)}" title="Click to edit"${seen.has(c.id) ? '' : ' class="new"'}><h2>${line(c.front)}</h2>${html(c.back)}${c.foot?.length ? `<footer>${c.foot.map(x => `<span>${esc(x)}</span>`).join('')}</footer>` : ''}</section>`).join(''); m.items.forEach(c => seen.add(c.id)); return }
  const key = m.front + '\u0000' + m.back
  if (m.mode === 'card' && key === was && m.open) { document.querySelector('.back').classList.add('open'); return }      // turn the card without redrawing its front
  was = key; document.body.innerHTML = `<main><div class="front${m.mode === 'card' ? ' new' : ''}">${line(m.front)}</div><div class="back${m.open ? ' open' : ''}">${html(m.back)}</div></main>`
} }
addEventListener('click', e => { const a = e.target.closest('a[href]'); if (a) { e.preventDefault(); post({ link: a.getAttribute('href') }); return } const s = e.target.closest('section[data-id]'); if (s && !String(getSelection())) post({ edit: s.dataset.id }) })
