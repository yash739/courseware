# Courseware

Study MIT OpenCourseWare offline: lectures beside their slides, with notes, flashcards, a calendar and a focus timer.
It runs on a Mac today, and is laid out so it can move to other platforms.

There's no account, no server and nothing to pay. Courses come straight from MIT, and your notes and progress stay on your Mac.

## Install

You need a Mac with an Apple chip (M1 or later) and macOS 26 or later. In Terminal:

```bash
git clone https://github.com/yash739/courseware ~/courseware-code && ~/courseware-code/install.sh
```

If your Mac offers to install Apple's free command line tools, click Install, wait for it to finish, and run the line again.
It builds the app on your Mac, which takes a few minutes the first time, and opens it. Then choose **Get more courses**.

**Updates:** the app looks for new code once a day and offers it on Home. You can also choose **Courseware > Check for Updates**.
To do it by hand, run `git pull` in `~/courseware-code`, then `./install.sh`. Neither touches your notes.

**Back up `~/Courseware`**, where your notes live, and `~/Library/Application Support/Courseware`, where your progress is. Nobody
else has a copy. Time Machine covers both.

**To remove it:** delete `~/Applications/Courseware.app` and `~/courseware-code`, and `~/Courseware` if you don't want the notes.

## Windows (early preview)

A native Windows app with the Mac app's pages: courses, lectures with slides and transcript, notes, pen writing, flashcards,
calendar, problem sets, bookmarks, focus timer, study rooms and themes. Not there yet: profiles for several people, reading
handwriting into text, and larger or smaller text. Making PDFs from LaTeX needs Tectonic installed by hand. It passes automated
checks on GitHub's Windows machines, but no person has tried it on a PC yet. In PowerShell:

```powershell
git clone -b windows-preview https://github.com/yash739/courseware $HOME\courseware-code; powershell -ExecutionPolicy Bypass -File $HOME\courseware-code\install.ps1
```

You need Git first (`winget install --id Git.Git -e`, then open PowerShell again). The installer offers to add the .NET 10 SDK and
Python if they're missing. All free. The app offers updates as this preview branch moves on.

## More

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

`install.sh` needs only Apple's command line tools. To change the web pages in `app/editor/`, you also need Node
(`brew install node`); commit `app/Resources/` with them, so others don't. The tests expect courses 15.401, 15.402 and 18.642 to be
added. Tectonic and Poppler from Homebrew are used if they're there, but aren't needed.

```bash
app/build.sh                     # builds, and installs to ~/Applications
app/build.sh stage               # only builds it, which is how the app updates itself
app/build.sh test                # builds "Courseware Test", which has its own settings
app/checks/run.sh                # the tests: no window, no sound, throwaway data
app/checks/run.sh updates        # takes a real update from a throwaway copy of this repository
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

The code is under the [MIT licence](LICENSE), which covers the code only, not MIT's courses. The licences of the libraries
inside it are in [app/LICENSES.txt](app/LICENSES.txt).
