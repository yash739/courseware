#!/usr/bin/env python3
"""Add a course from MIT OpenCourseWare to the library, or take one out.

    add_course.py 18-06-linear-algebra-spring-2010        (or its ocw.mit.edu address)
    add_course.py --remove 18.06                          (moves its files to the Trash)

Prints lines the app reads: "progress 0.42", "status …", "added <id>", "error …"."""

import json, re, shutil, sys, time, urllib.request, zipfile
from pathlib import Path
import build_catalog as B

OCW = "https://ocw.mit.edu"


def say(*a):
    print(*a, flush=True)


def get(url):
    return urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"}), timeout=30)


def add(name):
    m = re.search(r"(?:courses/)?([a-z0-9][a-z0-9-]*-(?:19|20)\d\d(?:-[a-z]+-(?:19|20)\d\d)?)/?", name.lower())
    if not m:
        return say("error That doesn't look like an MIT OpenCourseWare course address.")
    site = m[1]
    say("status Finding the course")
    have = json.loads((B.ROOT / "catalog.json").read_text()) if (B.ROOT / "catalog.json").exists() else []
    if any(c.get("site") == site for c in have):
        return say("error This course is already in your library.")
    page = get(f"{OCW}/courses/{site}/download/").read().decode("utf8", "replace")
    links = [
        u
        for u in re.findall(r'href="?([^" >]+\.zip)', page)
        if re.search(r"-(fall|spring|summer|january-iap|january-\w+|iap)-?\d{4}\.zip$", u.rsplit("/", 1)[1], re.I)
        and not re.match(r"[0-9a-f]{32}_", u.rsplit("/", 1)[1])
    ]
    if not links:
        return say("error MIT doesn't offer this course as a download.")
    url = links[0] if links[0].startswith("http") else OCW + links[0]
    if not url.startswith(OCW + "/"):
        return say("error The download isn't on MIT's site, so it was skipped.")
    zips = B.ROOT / "downloads"
    zips.mkdir(exist_ok=True)
    part = zips / (site + ".zip.part")
    tmp = B.LIB / (site + ".new")
    try:
        say("status Downloading")
        r = get(url)
        size = int(r.headers.get("Content-Length") or 0)
        done, last = 0, 0
        with open(part, "wb") as f:
            while b := r.read(1 << 18):
                f.write(b)
                done += len(b)
                if size and time.time() - last > 0.2:
                    last = time.time()
                    say(f"progress {done / size:.3f}")
        if size and done != size:
            return say("error The download stopped early. Try again.")
        say("status Unpacking")
        shutil.rmtree(tmp, ignore_errors=True)
        with zipfile.ZipFile(part) as z:
            for i in z.infolist():
                if i.filename.startswith("/") or ".." in Path(i.filename).parts:
                    return say("error The package has an unsafe file path, so it was skipped.")
            z.extractall(tmp)
        src = tmp if (tmp / "data.json").exists() else next((p.parent for p in tmp.glob("*/data.json")), None)
        if not src:
            return say("error The package isn't in the layout this app reads.")
        d = json.loads((src / "data.json").read_text())
        cid = re.sub(r"[^A-Za-z0-9.-]", "", str(d.get("primary_course_number") or site))
        if (B.LIB / cid).exists():
            cid = re.sub(r"[^A-Za-z0-9.-]", "", f"{cid}-{d.get('term', '')}-{d.get('year', '')}".lower())
        if (B.LIB / cid).exists():
            return say("error This course's folder already exists in the library.")
        src.rename(B.LIB / cid)
        say("status Organizing lessons and search")
        try:
            B.main([cid])
        except Exception:
            shutil.rmtree(B.LIB / cid, ignore_errors=True)
            raise
        part.replace(zips / (site + ".zip"))
        say("added", cid)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
        part.unlink(missing_ok=True)


def remove(cid):
    cat = B.load(B.ROOT / "catalog.json")
    c = next((c for c in cat if c["id"] == cid), None)
    if not c:
        return say("error That course isn't in the library.")
    trash = Path.home() / ".Trash"
    if not trash.is_dir():
        trash = B.ROOT / "removed"
        trash.mkdir(exist_ok=True)
    stamp = time.strftime("%H.%M.%S")
    for p in (B.LIB / cid, B.ROOT / "downloads" / (c.get("site", "") + ".zip")):
        if p.exists() and p != B.LIB:
            shutil.move(str(p), str(trash / f"{p.name} {stamp}"))
    B.save(
        [x for x in cat if x["id"] != cid],
        [x for x in B.load(B.ROOT / "search.json") if x["l"].split("/", 1)[0] != cid],
    )
    say("removed", cid)


if __name__ == "__main__":
    a = sys.argv[1:]
    try:
        remove(a[1]) if a[:1] == ["--remove"] and len(a) == 2 else add(a[0]) if len(a) == 1 else say(__doc__)
    except Exception as e:
        say(
            "error",
            "MIT's site couldn't be reached. Check your connection."
            if "urlopen" in str(e) or isinstance(e, TimeoutError)
            else f"{type(e).__name__}: {e}",
        )
        sys.exit(1)
