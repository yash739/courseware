# How Courseware works

```
MIT OpenCourseWare ──► tools/ (Python) ──► catalog.json, search.json, library/ ──► app/ (Swift)
                                                                                   │
                               your notes, ink, cards, progress ◄──────────────────┘
```

Two rules explain most of the design:

1. **Files are the interface.** The Python tools and the app never call each other's code. Tools write files and print
   lines of progress; the app reads both. Any other app that reads the same files is a full member of the family.
2. **Your work is plain files you own.** Notes are Markdown or LaTeX in an Obsidian vault. Nothing is in a database.

## The app, folder by folder

`app/Sources/Courseware/`, smallest dependency first. "Carries over" means the logic can be rewritten elsewhere without
thinking about macOS; "Mac only" means the idea carries over but the code doesn't.

| Folder | What it does | Carries over? |
|---|---|---|
| `Core/` | The catalog's types, progress, navigation, back and forward, the focus lock, video downloads | Yes, nearly all |
| `Search/` | Finds words in transcripts, slides and notes, grouped by course and lecture | `Results.match` and `snippet`, yes |
| `Study/` | Flashcards and their schedule, calendar planning, problem sets, bookmarks, focus timer | The logic, yes |
| `Notes/` | The vault, the editor, ink, reading pages, PDFs, sharing | `Ink.swift` and `Sharing.swift` mostly; views no |
| `Together/` | Study rooms: playing a lecture in step | Yes. The networking is already JavaScript |
| `Courses/`, `Lesson/` | Home, course and lesson pages, adding courses, the player | Views only |
| `People/` | A space for each person; a locked one is an encrypted disk image | The idea; the encryption is Mac only |
| `App/` | The window, sidebar, top bar, themes, text size, dividers, swipes | Themes yes; the rest is Mac only |
| `Checks/` | The tests. They ship inside the app but only run when asked | The list of what to test, yes |

### The objects that hold state

One of each lives for as long as the window does, and every view gets them from the SwiftUI environment.

| Object | Owns |
|---|---|
| `Library` | Courses, progress, the page you're on (`route`), each page's search text, the focus lock |
| `Vault` | The list of notes, rebuilt whenever a file in the vault changes |
| `Editor` | The one rich-text editor: a web page that moves between screens, because starting one is slow |
| `Paper` | Reading pages into text, compiling PDFs, converting between Markdown and LaTeX |
| `Updates` | Fetches new code from git, builds it here, and swaps the app in as it closes |
| `Player`, `Downloads` | What's playing, and video files |
| `Deck`, `Focus`, `Store`, `Room` | Flashcards, the timer, MIT's course list, the study room |

`Library.route` is the whole of navigation. Setting it opens a page; its `didSet` records history and refuses pages
that are locked while you focus. Nothing else should decide whether a page may open.

### Web pages inside the app

`app/editor/` is ordinary JavaScript, bundled by `build.mjs` into `app/Resources/` (not in git). It talks to the app by
posting small messages, so it can run in any browser shell that answers them.

| Page | Built from | Made with |
|---|---|---|
| Notes editor | `editor.js`, `theme.css` | Milkdown Crepe, KaTeX |
| Flashcards and formula sheet | `cards.js`, `cards.css` | Marked, KaTeX |
| Study room | `room.js` | PeerJS (WebRTC) |

## The tools

| Script | What it does |
|---|---|
| `add_course.py` | Downloads a course's package from MIT, unpacks it, rebuilds the catalog. Also removes one |
| `build_catalog.py` | Turns MIT's packages, each laid out differently, into lessons. Most of the hard-won knowledge is here |
| `get_videos.py` | Downloads the lecture recordings, resuming where it stopped |
| `handwriting/transcribe.py` | Photos, scans, ink and PDFs to Markdown or LaTeX; makes PDFs; converts between formats |

### How a page is read

1. **PP-DocLayoutV3** finds the pieces: headings, text, formulas, tables, pictures, and their reading order.
2. Printed pages are read piece by piece. Handwriting is read whole, or in bands above and below each drawing, so that
   nothing missed by step 1 is lost.
3. **GLM-OCR** turns each piece into Markdown with LaTeX formulas. Pictures are cut from the page at full resolution.
4. `compose` joins paragraphs across columns, puts captions under pictures and numbers on equations.
5. **Tectonic** makes the PDF. If a formula won't typeset, it's found by bisection and shown as typed, so one mistake
   never costs the whole page.

All of it runs on the Mac. Nothing is uploaded.

## Things that took a while to learn

- macOS moves the toolbar into a separate window in full screen, with a grey background of its own. `App/FullScreen.swift`
  deals with it, and draws the window's buttons, which macOS hides there.
- macOS doesn't scale an app's text. `App/Zoom.swift` gives the text styles sizes of our own. Use `.font(.sized(14))`,
  not `.font(.system(size: 14))`, for anything that should grow.
- The app must be stamped as built for the current macOS, or it gets the old look. `build.sh` does it with `vtool`.
- MIT's slides are often stored sideways. Ink on a PDF is kept in the page's own, unturned coordinates.
- The shared editor must be given a note again whenever that note changes state, or it shows the last one.
- PDFs are stretched while a divider moves and redrawn once at the end. Redrawing on every step is slow.

## Design rules

Nothing appears or disappears abruptly: use `.gentle()` to arrive and `Ease.swap` to change. Every surface follows the
theme. Every page has the same top row, from `.pageBar`. Only Home searches everything; other pages search themselves.
There is no AI in the app except the page reader, which runs locally and only when asked.
