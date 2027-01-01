# For anyone changing this code, people or AI

- Read `docs/ARCHITECTURE.md` first. File formats are in `docs/FORMATS.md`: change one, and you change it for every platform.
- Test with `app/checks/run.sh` before installing with `app/build.sh`. Never test in the installed app or on real notes.
- Look at pages with `app/checks/run.sh pictures`, in a light theme, a dark one and a neon one, at 900 points wide too.
- Format with `xcrun swift format format --in-place --recursive app/Sources` and `ruff format --line-length 120 tools`.
- People build this from `main`, and the app offers them whatever is pushed there. Push only what passes `run.sh` and `run.sh updates`.
- The first line of a commit message is shown to people as what's new, so write it for them.
- Nothing personal goes in git: `.gitignore` keeps notes, people, progress and MIT's files out. Keep it that way.
- Write comments and messages in plain words that say why, not what.
