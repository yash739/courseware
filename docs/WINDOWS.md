# Windows: parity with the Mac app

The Mac app is the reference; read its source before porting a feature. Tick a line only once it builds and passes its check on
GitHub's Windows machine. "Seen" in a pull of the pictures doesn't mean a person has tried it on a PC.

"Built" below means it compiles and its page opens on GitHub's Windows machine. Nobody has used any of it by hand yet, and pen
input, study rooms between two machines, downloads, and removing a course have not been exercised at all.

- [x] Themes (all nine), title bar and sidebar in the theme
- [x] Sidebar: every destination, courses that unfold, recent and completed
- [x] Home, course page, search
- [x] Lesson: video, captions, transcript, speed, slides, bookmarks, flashcard from a moment, present mode, draggable panes
- [x] Notes: list, types, tags, linking, Markdown and LaTeX; share and import .coursenote
- [x] Writing pad and writing on PDFs (needs a try with a real pen)
- [x] Flashcards and formula sheet, calendar, problem sets, bookmarks, focus timer and lock
- [x] Get more courses
- [x] Study together: rooms and call links (untested between two machines)
- [x] People, with passwords (an encrypted archive; see FORMATS.md)
- [x] Text size
- [x] Reading handwriting and scans (PyTorch; `.github/workflows/reader.yml` reads a test page)
- [x] install.ps1 fetches Tectonic and Pandoc

## Known problems

- An "Unspecified error" (COM 0x80004005) is logged once on the lesson page in some runs. Nothing visibly breaks. Cause unknown.
- Not tried by anyone: pen input, a room between two machines, downloads, removing a course, locking a profile on closing,
  reading a real photo, and any of it on ARM64.
