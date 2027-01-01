#!/bin/bash
# Tests for Courseware. They run a copy of the app on throwaway data, muted, and never touch your notes, progress or window.
#
#   checks/run.sh                     everything that needs no window: notes, pad, ink, people, focus, sharing, rooms, the library
#   checks/run.sh pictures [theme]    photographs the pages in a background window, into build/checks/pictures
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
    "$BIN" --check-notes -vault "$W/vault" -data "$W/data" -root "$W/root" -mute 1 -noteView Edit -pen "$FIX/pen.json" -merged "$FIX" 2>&1 | quiet | tee "$W/notes.log"
    for c in room ""; do rm -rf "$W/v2" "$W/d2"; mkdir -p "$W/v2" "$W/d2"; "$BIN" "--check${c:+-$c}" -vault "$W/v2" -data "$W/d2" -root "$ROOT" -mute 1 2>&1 | quiet; done | tee "$W/rest.log"
    if grep -q "FAIL\|PROBLEMS" "$W/notes.log" "$W/rest.log" || ! grep -q "^notes: no problems" "$W/notes.log"; then echo "Something failed."; exit 1; fi; echo "All good." ;;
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
*) sed -n '2,6p' "$0"; exit 2 ;;
esac
