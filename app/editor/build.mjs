// Bundles the notes editor (Milkdown Crepe, MIT licence) into ../Resources/editor so it works offline.  npm ci && node build.mjs
import { build } from 'esbuild'
import { readFile, copyFile } from 'node:fs/promises'
// Milkdown blanks links it doesn't know. Let this app's own lecture links and Obsidian's through; everything else stays blocked.
const links = { name: 'links', setup: b => b.onLoad({ filter: /preset-commonmark\/lib\/index\.js$/ }, async a => {
  const s = await readFile(a.path, 'utf8'), t = s.replace('"ftp:"', '"ftp:", "courseware:", "courseware-test:", "obsidian:"')
  if (s === t) throw new Error('link list not found'); return { contents: t }
}) }
const out = process.argv[2] ?? '../Resources/editor'
await build({ entryPoints: ['editor.js'], bundle: true, minify: true, format: 'iife', target: 'safari17', outfile: out + '/editor.js', plugins: [links], logLevel: 'error',
  loader: { '.woff2': 'dataurl', '.woff': 'empty', '.ttf': 'empty' } })
await copyFile('index.html', out + '/index.html')
// Flashcards and the formula sheet, into ../Resources/cards
const cards = process.argv[4] ?? '../Resources/cards'
await build({ entryPoints: ['cards.js'], bundle: true, minify: true, format: 'iife', target: 'safari17', outfile: cards + '/cards.js', logLevel: 'error', loader: { '.woff2': 'dataurl', '.woff': 'empty', '.ttf': 'empty' } })
await copyFile('cards.html', cards + '/index.html')
// The study room's connection code, into ../Resources/room
const room = process.argv[3] ?? '../Resources/room'
await build({ entryPoints: ['room.js'], bundle: true, minify: true, format: 'iife', target: 'safari17', outfile: room + '/room.js', logLevel: 'error' })
