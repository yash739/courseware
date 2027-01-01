# Courseware

Study MIT OpenCourseWare offline: lectures beside their slides, with notes, flashcards, a calendar and a focus timer.
It runs on a Mac today, and is laid out so it can move to other platforms.

- **Using it:** open **Courseware** from `~/Applications`. The shortcuts are below.
- **How it's built:** [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)
- **Every file it reads and writes:** [docs/FORMATS.md](docs/FORMATS.md)
- **Taking it to Windows, the web, tablets, phones and TVs:** [docs/PORTING.md](docs/PORTING.md)

## Shortcuts

| Keys | What they do |
|---|---|
| ⌘K | Play or pause |
| ⌘J, ⌘L | Back or forward 10 seconds |
| ⌘[, ⌘], or a two-finger swipe | Back or forward through pages |
| ⌥⌘←, ⌥⌘→ | Previous or next lesson |
| ⌘T | Add the lecture's time to your notes |
| ⌘B, ⇧⌘K | Bookmark this moment, or make a flashcard from it |
| ⌘R | Recompile the note you're editing |
| ⇧⌘M | Write on the PDF you're looking at |
| ⌘+, ⌘-, ⌘0 | Larger text, smaller text, actual size |
| ⌘1, ⇧⌘C, ⇧⌘N, ⇧⌘H, ⇧⌘G | Home, Calendar, Notes, new handwritten note, Study Together |
| ⌥⌘P | Present: only the lecture and slides, for sharing on a call |

## Building

You need a Mac with Apple silicon, macOS 26 and Xcode, plus `brew install node`. Tectonic and Poppler from Homebrew are used if
they're there, but aren't needed.

```bash
app/build.sh                     # builds, and installs to ~/Applications
app/build.sh test                # builds "Courseware Test", which has its own settings
app/checks/run.sh                # the tests: no window, no sound, throwaway data
app/checks/run.sh pictures       # photographs every kind of page, to look at a design
tools/handwriting/setup.sh       # once: downloads what reads handwriting and PDFs (2.8 GB)
```

## What's where

| Folder | What it is | In git? |
|---|---|---|
| `app/` | The Mac app, the web pages inside it, and its tests | yes |
| `tools/` | Python: adds courses, builds the catalog, reads pages | yes, except what `setup.sh` downloads |
| `docs/` | How it all works | yes |
| `library/`, `downloads/`, `catalog.json`, `search.json` | MIT's courses, and what's worked out from them | no |
| `Courseware Notes/` | Your notes, which are also an Obsidian vault | no, they're yours |
| `People/`, `Shared Notes/` | Other people's spaces, and notes put out for everyone | no |

Your progress is in `~/Library/Application Support/Courseware/progress.json`.

## Credit

The courses are MIT OpenCourseWare's, under [CC BY-NC-SA 4.0](https://ocw.mit.edu/terms). None of them are in this
repository, and Courseware isn't endorsed by MIT.
