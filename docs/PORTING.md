# Courseware everywhere: the plan

Facts here were checked on 1 January 2027. Anything not checked says so.

## The short version

Build **one web app**, then wrap it. A web version alone already covers Windows, Samsung tablets, iPads, phones and most TV
browsers. Wrapping the same code then gives each one a proper app. Keep the Mac app as it is, and share its files.

```
                     ┌── website (any browser, installable) ──► try it with no install
  web app ───────────┤
  (TypeScript)       ├── Android tablet and phone  (Capacitor)
                     └── Android TV       (Capacitor, its own remote-friendly screens)

  Swift app ─────────┬── Mac              (today)
                     └── iPad and iPhone  (share Core, Search, Study; new views; Apple Pencil)

  C# app ────────────── Windows          (WinUI 3; built with the free .NET SDK, no Visual Studio)

  all of them read and write the files in FORMATS.md
```

## The rule: no accounts, no storage, no hosting

Decided 1 January 2027: **we never run sign-in, never hold anyone's data, and never run a server.**
Every feature has to pass that test.

- Each person's notes and progress live on their device, or in a folder they own. Ours is only the code and the course list.
- "People" are names on one device, as in the Mac app. They aren't accounts.
- Moving between devices is the person's own cloud folder, or an exported file. Never our server.
- The web app ships as **one HTML file** that people download and open, not as a site we keep up. GitHub holds the downloads.
  Checked with a page that has no web address (`Origin: null`): MIT's course data and PDFs allow it. Recordings on archive.org
  answer too. Playing them, YouTube, and saving notes from a file opened this way still need trying in real browsers.
- There's no lost-data recovery, so the app has to make backing up easy and remind people to do it.
- Study rooms connect people directly. PeerJS's free public service only introduces them; a room must fail politely without it.

## Why this can work without a server

Tested from a made-up website address on 1 January 2027:

| What | Can a web page fetch it directly? |
|---|---|
| MIT's course pages and metadata (`ocw.mit.edu/…/data.json`) | **Yes** |
| The lecture recordings (archive.org) | **Yes**, including for offline copies |
| YouTube | Yes, through its player |
| MIT's course **search** (`api.learn.mit.edu`) | **No** sign of it. Ship our own list of courses instead |

So the web app can be one plain file: each visitor's browser gets courses straight from MIT, and we host none of them.

## Platform by platform

| Platform | How | Comes across | Different or missing |
|---|---|---|---|
| **Web** | TypeScript, installable, files kept in the browser | Lectures, slides, search, notes, cards, calendar, focus, rooms | Reading handwriting; encrypted spaces |
| **Windows** | A native app: C# and WinUI 3, with our web pages for the editor, cards and rooms | Nearly everything, with real folders, so Obsidian works, and LaTeX through Tectonic | Page reading needs a version that isn't Apple-only. WinUI's pen canvas is still experimental, so ink needs an early try |
| **Samsung tablet, Android** | The web app in Capacitor | All of web, offline videos, S Pen with pressure | LaTeX is compiled elsewhere |
| **iPad, iPhone** | SwiftUI, sharing `Core`, `Search` and `Study` | Nearly everything; Apple Pencil | iPhone is for watching, cards and reading, not writing |
| **Android TV** | Its own simple screens over the same code | Lectures, slides, resume where you stopped | No notes or typing. Must work entirely with a remote |

### What can be reused as it is

- `app/editor/`: the notes editor, flashcard pages and study rooms are already JavaScript.
- `docs/FORMATS.md` and `app/checks/fixtures/`: the contract, and samples to test against.
- `tools/build_catalog.py`: run it once over many courses and publish the results, rather than porting it.

### What has to be rewritten

`Core` (navigation, progress), `Results.match`, `Grade.next`, `Library.spread` (planning), `InkStroke.outline`, and every screen. Ink
uses the browser's Pointer Events, which report pressure; try real pens early, because I found no test results for the S Pen or Pencil.

### Reading handwriting away from a Mac

The reader uses Apple's MLX. Three ways round that, best first:

1. **Your Mac does it.** Write on the tablet, and a Mac on the same network reads it and sends back the text. Private and free.
2. **The same open models on Windows**, through another runtime. Needs a decent graphics card. Not tried.
3. **Leave it out** on devices that can't do it. A server of ours would break the rule above.

## Ideas worth stealing from each device

- **TV and tablet together.** The TV plays the lecture while the tablet beside you takes notes that know the exact second.
  Study rooms already keep two players in step, so this is mostly joined up.
- **Phone as a pocket deck.** Flashcards due today, a widget, and listening to lectures like a podcast.
- **Tablet as the page.** Full-screen ink with the slide pinned in a corner.
- **A link to a moment.** `…/15.401/options?t=754` opens that second of that lecture for anyone. This is the best way to spread it.
- **Course packs.** A `.coursenote` of someone's notes for a whole course, for a study group to start from.

## Keeping devices in step

Start simple, and only add what's needed:

1. **A shared folder.** Put the vault in iCloud, OneDrive or Syncthing. Works today for notes on computers.
2. **Export and import.** One file with a person's progress and notes, for moving to another machine.

Accounts and a syncing server are ruled out (see the rule above). In a browser, storage can be cleared by the browser or the
person, so the website must also save to a real folder where the browser allows it, and offer a backup file everywhere else.

Progress merges by the rule in FORMATS.md. Notes changed in two places keep both copies, as the Mac app already does.

## Getting it to people

| Where | Cost | What to know |
|---|---|---|
| **Website** | Free hosting is enough | No review, no install, instant updates |
| **Mac** | Apple Developer Program, $99 a year | Without it, macOS blocks the app for everyone who downloads it |
| **iPad, iPhone** | The same membership | TestFlight allows 10,000 outside testers; each build lasts 90 days |
| **Windows** | Microsoft Store: free for individuals | The Store also signs the app |
| **Android, tablet, TV** | Google Play: $25 once (from a third-party guide; check) | A new personal account needs 12 testers for 14 days first |

**How people get it:** they clone the repository and run `install.sh`, which builds the app on their own Mac. Later changes are
fetched from GitHub and built the same way, from inside the app. Nothing is downloaded ready-made, so macOS's warning about
unknown developers shouldn't come up. A ready-made zip also works, with the warning, but can't update itself.

The Mac app sets itself up on any Mac with Apple silicon and macOS 26: it makes its own folder and carries its tools. Apple's
command line tools (for Python) are the one thing to install, and the app offers them. Until it's signed, people must allow it
once in System Settings, under Privacy & Security. Gmail refuses the zip, because the app has JavaScript inside; use a Drive link.

## Rules to respect

MIT's courses are under **CC BY-NC-SA 4.0**, which shapes the whole thing:

- **It has to stay free.** Nobody may profit from the material. Paying for the app, or ads in it, would likely break that.
- **Credit MIT and the professors** on every course, link the licence, and say what was changed.
- **Anything derived from it**, such as our catalog and search index, goes out under the same licence.
- **No MIT name or logo** in the app's name, icon or advertising.
- Some items are marked "All rights reserved" and aren't covered. Link to those rather than copying them.
- The reader's models are open (GLM-OCR is MIT-licensed, PP-DocLayoutV3 is Apache 2.0). Keep their notices.

## The order I'd do it in

1. **Website: watch and read.** Courses, lectures beside slides, search, progress, links to a moment.
2. **Website: study.** Notes, flashcards, calendar, focus, `.coursenote` in and out. Installable and offline.
3. **Windows**, as a native app, installed and updated from the repository like the Mac one. Then the **Android tablet**.
4. **Mac for other people**: signed, so it opens without a warning.
5. **iPad**, then iPhone.
6. **Android TV**, with the tablet beside it.

Each step is useful by itself, so it's fine to stop after any of them.

## Decisions to make first

- **A name** that isn't MIT's and isn't taken.
- **Whose name is on it**, yours or a pen name. It's hard to change after the first public release.
- **Open source or not.** Opening it invites help and suits the material. MIT or Apache 2.0 would be simple choices for the code.

## Sources

[MIT's terms](https://ocw.mit.edu/terms) ·
[Apple: Developer ID](https://developer.apple.com/support/developer-id) ·
[Apple: TestFlight](https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview) ·
[Microsoft: free registration](https://blogs.windows.com/windowsdeveloper/2025/09/10/free-developer-registration-for-individual-developers-on-microsoft-store/) ·
[Microsoft and Apple fees compared](https://www.windowscentral.com/microsoft/windows-11/microsoft-store-drops-fees-for-individual-developers-apple-still-charges-usd99-per-year) ·
[Google Play: testing rule](https://support.google.com/googleplay/android-developer/answer/14151465) ·
[Android TV quality](https://developer.android.com/docs/quality-guidelines/tv-app-quality) ·
[Tauri 2](https://v2.tauri.app/blog/tauri-20/) ·
[Pointer Events](https://developer.mozilla.org/en-US/docs/Web/API/Pointer_events)
