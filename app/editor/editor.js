import { Crepe } from '@milkdown/crepe'
import { insert } from '@milkdown/kit/utils'
import { editorViewCtx } from '@milkdown/kit/core'
import { Selection, TextSelection } from '@milkdown/kit/prose/state'
import '@milkdown/crepe/theme/common/style.css'
import './theme.css'

const post = m => window.webkit?.messageHandlers?.note?.postMessage(m)
const F = Crepe.Feature
let crepe, touched = false, id = null, last = '', timer, asks = {}, n = 0

// Obsidian's own syntax must survive: undo the escapes a plain Markdown writer adds.
const tidy = s => s.replace(/\\\[\\\[([^\]\n]+?)(?:\\?\]){2}/g, '[[$1]]').replace(/(^|\n)((?:> ?)+)\\\[!/g, '$1$2[!')

const upload = file => new Promise((ok, no) => {
  const r = new FileReader(), k = ++n
  r.onload = () => { asks[k] = [ok, no]; post({ image: k, name: file.name, data: r.result.split(',')[1] }) }
  r.onerror = no; r.readAsDataURL(file)
})
// a picture may sit beside the note, or be named from the top of the vault
let base = ''
const path = u => u.split('/').map(x => { try { return encodeURIComponent(decodeURIComponent(x)) } catch { return encodeURIComponent(x) } }).join('/')
const pictures = window.notePictures || 'courseware-note://vault/'      // each platform serves the vault its own way
const local = u => /^(https?|data|blob):/.test(u) ? u : pictures + (base ? path(base) + '/' : '') + path(u) + '?alt=' + encodeURIComponent((() => { try { return decodeURIComponent(u) } catch { return u } })())

async function make(md, fresh) {
  const old = crepe, root = document.createElement('div'); root.className = 'page'
  crepe = new Crepe({
    root, defaultValue: md, preserveSource: true, ariaLabel: 'Notes',
    features: { [F.TopBar]: true, [F.AI]: false, [F.Mermaid]: false, [F.Mdx]: false },
    featureConfigs: {
      [F.Placeholder]: { text: 'Write notes, or type / for headings, lists, tables and maths', mode: 'doc' },
      [F.ImageBlock]: { onUpload: upload, proxyDomURL: local },
    },
  })
  crepe.on(l => l.updated(() => { clearTimeout(timer); timer = setTimeout(save, 400) }))
  await crepe.create()
  if (fresh) root.querySelector('.milkdown')?.classList.add('fresh')      // ease in when a note is opened, not when it's refreshed
  document.body.replaceChildren(root); await old?.destroy()
}
const read = () => tidy(crepe.getMarkdown())
function save() {
  clearTimeout(timer); timer = null
  if (!crepe || id === null) return null
  const s = read(); if (s === last) return null
  last = s; post({ id, text: s }); return s
}
let queue = Promise.resolve(), shown = null
window.note = {
  // open a note; whatever was being typed in the last one is saved first
  open: (i, md, dir = '') => queue = queue.then(async () => { save(); base = dir; const y = i === id ? scrollY : 0; id = null; await make(md, i !== shown); shown = i; clearTimeout(timer); touched = false; id = i; last = read(); scrollTo(0, y); post({ ready: i }) }),
  save, text: read,
  // a link to a moment in the lecture, typed in at the cursor
  stamp: (text, href, after = ' ') => queue = queue.then(() => {
    const v = crepe.editor.ctx.get(editorViewCtx), { schema } = v.state
    if (!touched) v.dispatch(v.state.tr.setSelection(Selection.atEnd(v.state.doc)))
    const { $from } = v.state.selection, before = $from.parent.textBetween(0, $from.parentOffset), tr = v.state.tr
    if (before && !/\s$/.test(before)) tr.insertText(' ')
    tr.replaceSelectionWith(schema.text(text, [schema.marks.link.create({ href })]), false).removeStoredMark(schema.marks.link).insertText(after)
    v.dispatch(tr.scrollIntoView()); touched = true; v.focus(); save()
  }),
  // At the cursor, or at the end if this note hasn't been clicked in yet. A block goes on its own line after the cursor's.
  add: (md, inline) => queue = queue.then(() => {
    const v = crepe.editor.ctx.get(editorViewCtx), { doc } = v.state
    if (!touched) v.dispatch(v.state.tr.setSelection(Selection.atEnd(doc)))
    if (!inline) {
      const { $from } = v.state.selection, top = $from.depth ? $from.after(1) : doc.content.size, here = $from.depth === 1 && $from.parent.type.name === 'paragraph' && !$from.parent.content.size
      if (!here) { const p = v.state.schema.nodes.paragraph.create(), tr = v.state.tr.insert(top, p); v.dispatch(tr.setSelection(TextSelection.create(tr.doc, top + 1))) }
    }
    crepe.editor.action(insert(md, inline)); touched = true; v.focus(); v.dispatch(v.state.tr.scrollIntoView()); save()
  }),
  image: (k, path) => { const a = asks[k]; delete asks[k]; path ? a?.[0](path) : a?.[1](new Error('not saved')) },
  top: () => scrollTo(0, 0),
  theme: css => { let s = document.getElementById('theme'); if (!s) { s = document.createElement('style'); s.id = 'theme' } s.textContent = css; document.head.append(s) },
}
// A lecture time jumps straight there; other links open with Command held, as in Obsidian's editor.
addEventListener('click', e => {
  const a = e.target.closest?.('a[href]'); if (!a) return
  const h = a.getAttribute('href')
  if (/^courseware/.test(h) || e.metaKey) { e.preventDefault(); e.stopPropagation(); post({ link: h }) }
}, true)
addEventListener('focusin', e => { if (e.target.closest?.('.ProseMirror')) touched = true })
addEventListener('blur', save)
post({ loaded: 1 })
