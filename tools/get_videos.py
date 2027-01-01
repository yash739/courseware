#!/usr/bin/env python3
"""Download the official lecture MP4s (from MIT OCW and archive.org). Safe to rerun: finished files are skipped,
partial ones resume.   python3 get_videos.py [--list]"""

import glob, json, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

LIB = Path(__file__).resolve().parents[1] / "library"


def jobs():
    out = {}
    for f in sorted(glob.glob(str(LIB / "*/resources/*/data.json"))):
        d = json.load(open(f))
        if d.get("resourcetype") != "Video":
            continue
        course = LIB / Path(f).relative_to(LIB).parts[0]
        if (d.get("file") or "").endswith(".mp4"):
            url = "https://ocw.mit.edu" + d["file"]
        else:
            url = d["video_files"]["archive_url"].replace("http://www.", "https://")
        out[course / "static_resources" / url.rsplit("/", 1)[1]] = url  # where MIT's offline pages look for them
    return out


def get(item):
    dst, url = item
    if dst.exists():
        return f"have {dst.name}"
    part = dst.with_suffix(".mp4.part")
    for _ in range(5):
        r = subprocess.run(
            ["curl", "-sSfL", "--retry", "5", "--retry-delay", "3", "-C", "-", "-o", part, url],
            capture_output=True,
            text=True,
        )
        if r.returncode == 0:
            part.rename(dst)
            return f"done {dst.name} {dst.stat().st_size / 1e6:.0f} MB"
    return f"FAILED {dst.name}: {r.stderr.strip()[-200:]}"


if __name__ == "__main__":
    j = jobs()
    if "--list" in sys.argv:
        for k, v in j.items():
            print(k.name, v)
        sys.exit(print(len(j), "videos"))
    with ThreadPoolExecutor(4) as ex:
        for line in ex.map(get, j.items()):
            print(line, flush=True)
