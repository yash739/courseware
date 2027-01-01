# Courseware

A Mac app for studying MIT OpenCourseWare courses, stored on this Mac.

Open **Courseware** from `~/Applications`.

| Shortcut | Does |
|---|---|
| ⌘K | Play or pause |
| ⌘J, ⌘L | Back or forward 10 seconds |
| ⌘[, ⌘] | Back or forward, as in a browser |
| ⌥⌘←, ⌥⌘→ | Previous or next lesson |
| ⌘T | Add the lecture's time to your notes |
| ⌘R | Recompile the note you're editing |
| ⌘+, ⌘-, ⌘0 | Larger text, smaller text, actual size |
| Two-finger swipe | Back or forward |
| ⇧⌘M | Write on the PDF you're looking at, a note's own included |
| ⌘1, ⇧⌘C, ⇧⌘N, ⇧⌘H, ⇧⌘G | Home, Calendar, Notes, New Handwritten Note, Study Together |
| ⌥⌘P | Present: only the lecture and slides, for sharing on a call |
| ⌘B | Bookmark this moment |
| ⇧⌘K | New flashcard, linked to the lecture |
| ⇧⌘F, ⇧⌘P, ⇧⌘B | Flashcards & Formulas, Problem Sets & Exams, Bookmarks |
| ⇧⌘M | Get More Courses |
| ⌘, | Theme |

## What's where

- `library/`: MIT's offline packages, with the lecture videos in each course's `static_resources/`
- `downloads/`: the original zip files from ocw.mit.edu
- `catalog.json`, `search.json`: made from the packages by `tools/build_catalog.py`
- `tools/get_videos.py`: downloads any missing lecture videos (safe to run again)
- Every note is one kind of thing, whether typed, handwritten or uploaded. A note made from pages has its own folder with the text (`.md`, or `.tex` and `.pdf`), `pictures/`, pad ink (`.ink`) and the original pages. `.coursenote` files are notes shared between people; each is checked before anything is added.
- Writing pad: pen strokes from a tablet, trackpad or mouse are kept in the note's folder as `.ink`, with a PDF of the pages. Ink on MIT's PDFs is in `Courseware Notes/Marked PDFs/`; the PDFs themselves are never changed. ⇧⌘M marks up the document you're on; P, H and E pick pen, highlighter and eraser.
- `tools/handwriting/`: reads pages on this Mac: PP-DocLayoutV3 finds the layout and pictures, GLM-OCR reads, Tectonic makes PDFs, Pandoc converts. `transcribe2.py` does the work; `setup.sh` downloads it all again (about 2.8 GB) if it's ever lost.
- `Courseware Notes/`: your notes, as Markdown. This folder is also an Obsidian vault. Flashcards and formulas are in its `Flashcards/` folder, one file per course: a `## Front` heading with the back below it.
- `tools/add_course.py`: adds or removes a course (what Get More Courses runs)
- `app/`: the app's source; `app/editor/` holds the notes editor and study room code. `app/build.sh` builds and installs it; `app/build.sh test` makes a separate test copy.

Progress, bookmarks, card schedules and your study plan are in `~/Library/Application Support/Courseware/progress.json`.

To check every PDF and video opens:

    ~/Applications/Courseware.app/Contents/MacOS/Courseware --check

Course materials are from MIT OpenCourseWare, licensed CC BY-NC-SA 4.0.
