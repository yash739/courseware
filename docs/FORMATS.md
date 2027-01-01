# File formats

Everything an app on another platform needs to read and write the same courses and notes. Text is UTF-8. Unknown keys
must be kept when a file is rewritten, so that older and newer apps can share one folder.

**Dates in JSON** are seconds since 1 January 2001, UTC (Swift's default). Add 978307200 for Unix time. **Days** are
`YYYY-MM-DD` in local time.

## catalog.json

Written by `tools/build_catalog.py`. A list of courses:

| Key | Meaning |
|---|---|
| `id` | MIT's number, such as `15.401`. Also the folder name in `library/` |
| `title`, `term`, `level`, `about`, `instructors` | As MIT gives them |
| `site` | The course's name in its ocw.mit.edu address |
| `image`, `home` | Paths inside `library/` |
| `pages` | MIT's own pages: `title`, `path` |
| `sections` | `title`, optional `when` ("Sessions 2–4"), and `lessons` |

A lesson has `id` (`15.401/part-i-of-options`, and never changes), `title`, `by`, `summary`, `when`, `seconds` (estimated
length), `docs`, `readings` and maybe a `video`.

- **doc:** `id`, `title`, `file` (inside `library/`), `kind` (`pdf`, `html`, `zip` and so on)
- **video:** `youtube` (its id), `url` (MP4), `file` (where a download goes), `bytes`, `captions` (WebVTT), `transcript`
  (PDF), `start` and `end` in seconds, since several lessons can share one recording

## search.json

A flat list of passages: `l` lesson id, `x` the text, and either `t` (seconds into the lecture) or `d` and `p` (document id and
page, from 0). To match, lower-case both sides and turn every dash and slash into a space (`fold` in `Core/Models.swift`).

## progress.json

One per person. Every key is optional.

| Key | Meaning |
|---|---|
| `lessons` | By lesson id: `position` and `length` in seconds, `done`, `seen` (date) |
| `pages` | By document id: the last page read |
| `days`, `focus` | By day: seconds watched, and focus sessions finished |
| `plan` | `{id, lesson, day}` |
| `bookmarks` | `{id, lesson, label, made}` with `time`, or `doc` and `page` |
| `recall` | By card id: `due` (day), `days` (gap), `ease`, `seen` (count) |
| `worked` | Ids of finished problem sets |
| `opened` | By course id: when it was last opened |
| `mine` | This person's course ids. Missing means every course on the machine |

**To merge two copies:** for each lesson keep the one with the later `seen`, and never turn a `done` back. Add up
`days` and `focus` from different devices; for everything else, keep both lists and drop repeats.

## The vault

A folder, which is also an Obsidian vault. Every note has a `.md` file, and its properties say what it is:

```yaml
---
lesson: "15.401/part-i-of-options"    # optional
course: "Finance Theory I"            # optional, by title
type: "Exam Prep"                     # optional
tags:
  - courseware                        # added by the app, and not shown
  - options
source: "courseware://lesson/15.401/part-i-of-options"
courseware: "paper"                   # the text isn't here: see below
---
```

- **A typed note** is just that file, usually `<Course>/<Lesson>.md`.
- **A note made from pages, or in LaTeX,** has a folder named after it:

| File | What it is |
|---|---|
| `<Title>.md` | The text. With `courseware: "paper"`, only a cover that shows the PDF in Obsidian |
| `<Title>.tex`, `<Title>.pdf` | The text and its PDF, for LaTeX notes |
| `<Title>.ink` | Handwriting from the pad |
| `<Title> (original).pdf` | The pages it came from |
| `<Title> (on the PDF).ink` | Ink on top of the typeset PDF |
| `pictures/` | Pictures taken from the pages |

Picture paths are relative to the note, or else to the top of the vault. Ink on MIT's own PDFs is in `Marked PDFs/`.
Links into a lecture look like `courseware://lesson/<lesson id>?t=<seconds>`.

**Flashcards** are in `Flashcards/<Course>.md`, with `courseware: cards` and the course's **id** in `course`:

```markdown
## What does beta measure?

How much an asset moves with the market.

%% card id=a1b2c3 kind=card lesson=15.401/part-i-of-risk-and-return t=754 %%
```

The last line is how the app knows a card: `lesson` (percent-encoded) and `t` (seconds) are optional. `kind` is `card` or
`formula`; a formula is also on the formula sheet. The schedule is in `progress.json`, worked out by
`Grade.next` in `Study/Cards.swift`: *Again* starts over, *Hard* ×1.2, *Good* ×`ease`, *Easy* ×`ease`×1.3, with `ease` kept
between 1.3 and 3 and gaps under a year.

## .ink

JSON: `{"version": 1, "paper": "Ruled", "pages": [[stroke, …], …], "under": {…}}`

A stroke is `{"c": colour 0–3, "m": true for a highlighter, "p": [x, y, width, x, y, width, …]}`. Numbers are whole
twentieths of a point, from the top left. A pad page is 595 × 842 points. `paper` is `Ruled`, `Grid`, `Dots` or `Blank`.
`under` keeps the words beneath the ink on each page, so the app can warn when a recompile has changed them.

Draw a stroke as a smooth curve through its points, as wide at each as its width. `InkStroke.outline` shows how to make one
solid shape of it.

## .coursenote

Notes to give to someone else. JSON: `{"format": "courseware-note", "version": 1, "app": "Courseware", "notes": […]}`. Each note
has `title`, `kind`, `course`, `lesson`, `tags`, and some of `markdown`, `latex`, `ink`, `marks`, `original` (a PDF) and
`pictures` (by file name). Files are base64.

**Never trust one.** Before writing anything, `Sharing.check` refuses names with paths in them, pictures that aren't
pictures, damaged PDFs or ink, and LaTeX that could read or write other files. A port must make the same checks.

## People

`People/people.json` lists `{id, name, tint, locked}`. The person with id `main` uses the folders above; anyone else has
`People/<id>/Notes`, `Progress` and `PDFs`. If `locked`, that folder is the mount point of `People/<id>.sparsebundle`, an
AES-256 disk image. The password is never stored.

On Windows a locked person is `People/<id>.coursewarelock` (AES-256-GCM, PBKDF2-SHA256, 600,000 rounds). Neither app can open
the other's locked spaces.

## What the tools print

One thing per line, for the app to show: `status <words>`, `progress <0–1>`, `note <words>`, `error <words>`, then `done`.
`add_course.py` also prints `added <course id>`.

## Study rooms

`room.js` sends small JSON messages over WebRTC. The host passes each on to everyone: `{"feed": {lesson, title, youtube, t,
playing, rate}}`, `{"call": "<Meet link>"}`, `{"people": […]}`, `{"end": "<why>"}`.
