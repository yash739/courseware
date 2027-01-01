#!/bin/bash
# Tests for Courseware. They run a copy of the app on throwaway data, muted, and never touch your notes, progress or window.
#
#   checks/run.sh                     everything that needs no window: notes, pad, ink, people, focus, sharing, rooms, the library
#   checks/run.sh pictures [theme]    photographs the pages in a background window, into build/checks/pictures
#   checks/run.sh updates             takes an update from a throwaway repository, start to finish (about two minutes)
#   checks/run.sh fullscreen [theme]  waits until the Mac is idle, then takes over the screen for about four seconds
set -euo pipefail
cd "$(dirname "$0")/.."
APP="$PWD"; ROOT="$(cd .. && pwd)"; W="$APP/build/checks"; FIX="$APP/checks/fixtures"; THEME="${2:-ember}"
mkdir -p "$W"

# A small library of its own: three courses, with the real files linked in.
root() {
    rm -rf "$W/root"; mkdir -p "$W/root/library"; ln -s "$ROOT/tools" "$W/root/tools"; ln -s "$ROOT/search.json" "$W/root/search.json"
    python3 - "$ROOT/catalog.json" "$W/root" <<'P'
import json, os, sys
courses = [c for c in json.load(open(sys.argv[1])) if c["id"] in ("15.401", "15.402", "18.642")]
json.dump(courses, open(sys.argv[2] + "/catalog.json", "w"))
for c in courses:
    os.symlink(os.path.join(os.path.dirname(sys.argv[1]), "library", c["id"]), f"{sys.argv[2]}/library/{c['id']}")
P
}

case "${1:-all}" in
all)
    ./build.sh test >/dev/null; root; rm -rf "$W/vault" "$W/data"; mkdir -p "$W/vault" "$W/data"
    BIN="$APP/build/Courseware Test.app/Contents/MacOS/Courseware"; quiet() { grep -v "^20[0-9][0-9]-\|CoreGraphics PDF" || true; }
    Q=(-mute 1 -ApplePersistenceIgnoreState YES); rm -rf "$W"/{v2,d2,v3,d3,new}; mkdir -p "$W"/{v2,d2,v3,d3,new/out}   # the parts don't depend on each other
    "$BIN" --check-notes -vault "$W/vault" -data "$W/data" -root "$W/root" "${Q[@]}" -noteView Edit -pen "$FIX/pen.json" -merged "$FIX" 2>&1 | quiet >"$W/notes.log" &
    "$BIN" --check-room -vault "$W/v2" -data "$W/d2" -root "$ROOT" "${Q[@]}" 2>&1 | quiet >"$W/room.log" &
    "$BIN" --check -vault "$W/v3" -data "$W/d3" -root "$ROOT" "${Q[@]}" 2>&1 | quiet >"$W/library.log" &
    # A Mac that has never had Courseware: the first launch must leave an empty library and working tools.
    "$BIN" --shots -root "$W/new/Courseware" -vault "$W/new/Courseware/Courseware Notes" -data "$W/new/data" -out "$W/new/out" "${Q[@]}" >/dev/null 2>&1 || true
    if [ -s "$W/new/out/home.png" ] && /usr/bin/python3 "$W/new/Courseware/tools/add_course.py" >/dev/null && [ "$("$BIN" --pdf-text "$FIX/paper.pdf" 2>/dev/null | wc -w)" -gt 50 ]; then echo "new Mac: no problems"; else echo "FAIL: a new Mac doesn't set itself up"; fi >"$W/new.log"
    wait; L=("$W"/{notes,room,library,new}.log); cat "${L[@]}"
    if grep -q "FAIL\|PROBLEMS" "${L[@]}" || [ "$(grep -l "no problems" "${L[@]}" | wc -l)" -ne 4 ]; then echo "Something failed."; exit 1; fi; echo "All good." ;;
updates)
    U="$W/updates"; rm -rf "$U"; mkdir -p "$U/apps"; G=(git -c user.name=check -c user.email=check@example.invalid -c init.defaultBranch=main)
    # What's in this folder now, committed or not, as a project someone else could clone.
    mkdir "$U/project"; (cd "$ROOT" && git ls-files -co --exclude-standard -z | xargs -0 tar cf -) | tar xf - -C "$U/project"
    (cd "$U/project" && "${G[@]}" init -q && "${G[@]}" add -A && "${G[@]}" commit -qm "First version")
    git clone -q "$U/project" "$U/mine"; (cd "$U/mine/app" && ./build.sh test >/dev/null 2>"$U/build.log") || { tail -5 "$U/build.log"; exit 1; }
    cp -R "$U/mine/app/build/Courseware Test.app" "$U/apps/"; A="$U/apps/Courseware Test.app"
    echo "# A new line" >>"$U/project/tools/add_course.py"; (cd "$U/project" && "${G[@]}" commit -qam "Something new")
    mkdir -p "$U/v" "$U/d"; "$A/Contents/MacOS/Courseware" --check-update -source "$U/mine" -vault "$U/v" -data "$U/d" -root "$U/root" -mute 1 -ApplePersistenceIgnoreState YES 2>/dev/null || true
    if [ "$(plutil -extract CoursewareCommit raw "$A/Contents/Info.plist")" = "$(git -C "$U/project" rev-parse HEAD)" ] && codesign -v "$A"; then echo "updates: no problems"; else echo "FAIL: the app didn't update"; exit 1; fi ;;
pictures)
    ./build.sh test >/dev/null; O="$W/pictures"; rm -rf "$O" "$W/tour"; mkdir -p "$O" "$W/tour"; python3 checks/seed.py "$W/tour"; : >"$W/tour.log"
    for t in found looks lock panes; do
        open -g -n --stdout "$W/tour.log" "build/Courseware Test.app" --args -out "$O" -look "$THEME" -vault "$W/tour/vault" -data "$W/tour/data" -root "$ROOT" -mute 1 -ApplePersistenceIgnoreState YES "-$t" 1 --tour
        for _ in $(seq 120); do sleep 1; grep -q "tour done" "$W/tour.log" && break; done; cat "$W/tour.log"; : >"$W/tour.log"; sleep 1
    done; echo "Pictures are in $O" ;;
fullscreen)
    ./build.sh test >/dev/null; mkdir -p "$W/v3" "$W/d3"; rm -f "$W/full.png"; : >"$W/full.log"; idle() { ioreg -c IOHIDSystem -r -d 1 | awk -F'= ' '/"HIDIdleTime"/{printf "%d\n",$2/1e9; exit}'; }
    until [ "$(idle)" -ge 15 ]; do sleep 2; done
    open -n --stdout "$W/full.log" "build/Courseware Test.app" --args -out "$W" -vault "$W/v3" -data "$W/d3" -root "$ROOT" -mute 1 -theme "$THEME" -ApplePersistenceIgnoreState YES --check-full
    for _ in $(seq 20); do sleep 1; grep -q "full screen:\|no window" "$W/full.log" && break; done; grep "lights\|full screen" "$W/full.log"; echo "The picture is $W/full.png" ;;
*) sed -n '2,7p' "$0"; exit 2 ;;
esac
