#!/usr/bin/env python3
"""Turn the unpacked OCW packages into catalog.json (courses > sections > lessons) and search.json (text by page and time).

build_catalog.py            rebuild every course in library/
build_catalog.py 18.06      rebuild just these, keeping the rest
"""

import glob, json, os, re, shutil, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from urllib.parse import unquote
from pages import events

ROOT = Path(os.environ.get("COURSEWARE_ROOT") or Path(__file__).absolute().parents[1])
LIB = ROOT / "library"
load = lambda p: json.loads(Path(p).read_text())
slug = lambda h: (m := re.search(r"resources/([^/]+)", h)) and unquote(m[1])
clean = lambda t: re.sub(r"\s*\((PDF|ZIP)[^)]*\)\s*$", "", t.replace("−", "-")).strip(" .")
junk = lambda t: re.sub(
    r"[\ue000-\uf8ff\x00-\x1f\x7f-\x9f\ufffd\s]+", " ", t
).strip()  # symbol-font leftovers in PDF text
strip = lambda s: (
    re.sub(r"\s+", " ", " ".join(e[-1] for e in events(s) if e[0] in ("text", "link")))
    .replace(" .", ".")
    .replace(" ,", ",")
    .strip()
)


class Course:
    def __init__(self, cid):
        self.id, self.dir = cid, LIB / cid
        self.res = {Path(f).parent.name: load(f) for f in glob.glob(str(self.dir / "resources/*/data.json"))}
        self.used = set()

    def page(self, p):
        return events(load(self.dir / "pages" / p / "data.json").get("content"))

    def local(self, f):
        """Path inside library/ of a file named in the metadata."""
        if not f:
            return None
        p = self.dir / "static_resources" / unquote(f.rsplit("/", 1)[1])
        return p.relative_to(LIB).as_posix() if p.exists() or p.suffix == ".mp4" else None

    def doc(self, s, title=None):
        d = self.res.get(s)
        f = d and self.local(d.get("file"))
        if not f or d["resourcetype"] in ("Video", "Image"):
            return None
        self.used.add(s)
        return {
            "id": f"{self.id}/{s}",
            "title": clean(title or d["title"]),
            "file": f,
            "kind": Path(f).suffix[1:].lower(),
        }

    def video(self, s):
        d = self.res[s]
        v = d["video_files"]
        self.used.add(s)
        first = lambda one, many: v.get(one) or next((x["file"] for x in v.get(many) or []), None)
        src = d.get("file") or v["archive_url"]
        t = self.local(first("video_transcript_file", "video_transcript_resources"))
        return {
            "youtube": d["video_metadata"]["youtube_id"],
            "file": self.local(src),
            "start": float(d.get("start_time") or 0),
            "url": "https://ocw.mit.edu" + d["file"] if d.get("file") else src.replace("http://www.", "https://"),
            "end": float(d.get("end_time") or 0) or None,
            "captions": self.local(first("video_captions_file", "video_captions_resources")),
            "transcript": t,
            "bytes": int(d.get("file_size") or 0),
        }

    def lesson(self, key, title, video=None, docs=(), summary="", by=""):
        seen, out = set(), []
        for d in docs:
            if d and d["file"] not in seen:
                seen.add(d["file"])
                out.append(d)
        return {"id": f"{self.id}/{key}", "title": title, "by": by, "summary": summary, "video": video, "docs": out}


def rows(ev):
    """Table rows as lists of cells; each cell is its texts and links."""
    out = []
    for e in ev:
        if e[0] == "row":
            out.append([])
        elif e[0] == "cell" and out:
            out[-1].append([])
        elif e[0] in ("text", "link") and out and out[-1]:
            out[-1][-1].append(e)
    return out


words = lambda cell: " ".join(e[-1] for e in cell if e[0] == "text").strip()
links = lambda cell: [slug(e[1]) for e in cell if e[0] == "link" and slug(e[1])]


def c18642(c):
    names, by, last = {}, {}, None
    for e in c.page("calendar"):
        if e[0] == "text":
            if m := re.match(r"Lecture (\d+)(?:: (.*))?$", e[1]):
                last = int(m[1])
                names[last] = m[2] or ""
            elif last and last not in by and not e[1].startswith("Student"):
                by[last] = re.sub(r"^(Math|Applications) Lecture: ", "", e[1])
            elif last and "Presentation" in e[1]:
                names[last] = names[last] or "Student presentations"
    secs = []
    for w in range(1, 16):
        ls, cur = [], None
        for e in c.page(f"week-{w}"):
            if e[0] == "head" and (m := re.match(r"Lecture (\d+)", e[2])):
                cur = {"n": int(m[1]), "v": [], "d": [], "r": None}
                ls.append(cur)
            elif e[0] == "text" and cur and re.fullmatch(r"(Suggested Readings?|Read):", e[1]):
                cur["r"] = []
            elif e[0] == "head" and cur and cur["r"] is not None:
                cur["r"].append(None)
            elif cur and cur["r"] is not None and e[0] == "text" and re.match(r"See$|, due", e[1]):
                cur["r"].append(None)
            elif cur and cur["r"] is not None and None not in cur["r"] and e[0] == "text" and len(e[1]) > 20:
                cur["r"].append({"text": e[1], "url": None})
            elif cur and cur["r"] and cur["r"][-1] and e[0] == "link" and re.match(r"https?://(?!.*ocw\.mit)", e[1]):
                cur["r"][-1]["url"] = e[1]
            elif e[0] == "link" and cur and (s := slug(e[1])):
                if s in c.res and c.res[s]["resourcetype"] == "Video":
                    cur["v"].append(s)
                else:
                    cur["d"].append(c.doc(s, e[2]))
        out = []
        for l in ls:
            n = l["n"]
            at = len(out)
            for s in l["v"]:
                t = c.res[s]["title"]
                parts = len(l["v"]) > 1
                who = ["Peter Kempthorne", "Jake Xia", "Vasily Strela"][l["v"].index(s)] if parts else by.get(n, "")
                out.append(c.lesson(s, t, c.video(s), l["d"], strip(c.res[s].get("content")), who))
            if not l["v"]:
                out.append(
                    c.lesson(
                        f"lecture-{n}",
                        f"Lecture {n}: {names.get(n) or 'Student presentations'}",
                        None,
                        l["d"],
                        "MIT hasn't published a recording or slides for this session.",
                        "" if by.get(n, "").startswith("Final") else by.get(n, ""),
                    )
                )
            read = [x for x in l["r"] or [] if x]
            if read:
                for x in out[at:]:
                    x["readings"] = read
        if not ls:
            out.append(
                c.lesson(
                    f"week-{w}",
                    "Student presentations",
                    None,
                    [],
                    "Lectures 15 and 16 were student project presentations, so there are no recordings.",
                )
            )
        secs.append({"title": f"Week {w}", "lessons": out})
    docs = [(slug(e[1]), e[2]) for e in c.page("problem-sets") if e[0] == "link" and slug(e[1])]
    due = {}  # "See Problem Set 2, due one day after lecture 7"
    for w in range(1, 16):
        ev = c.page(f"week-{w}")
        for x, y in zip(ev, ev[1:]):
            if (
                x[0] == "link"
                and y[0] == "text"
                and (m := re.match(r"Problem Set (\d)", x[2]))
                and (n := re.match(r",? *(due .*?)\.?$", y[1]))
            ):
                due[m[1]] = n[1]
    sets, cur = [], None
    for s, t in docs:
        if m := re.match(r"Problem Set (\d)", t):
            cur = c.lesson(f"pset-{m[1]}", f"Problem Set {m[1]}", None, [])
            sets.append(cur)
            cur.update({"due": due[m[1]]} if m[1] in due else {})
        if (d := c.doc(s, t)) and cur:
            cur["docs"].append(d)
    return secs + [{"title": "Problem sets", "lessons": sets}]


def c15401(c):
    secs = []
    order = [
        "introduction-and-course-overview",
        "present-value-relations",
        "fixed-income-securities",
        "equities",
        "forward-and-futures-contracts",
        "options",
        "risk-and-return",
        "portfolio-theory",
        "the-capm-and-apt",
        "capital-budgeting",
        "efficient-markets",
        "course-summary",
    ]
    for p in order:
        base = f"video-lectures-and-slides/{p}"
        ev = c.page(base)
        docs, vids, last = [], [], None
        for e in ev:
            if e[0] == "link" and (s := slug(e[1])) in c.res:
                if c.res[s]["resourcetype"] == "Video":
                    vids.append([s, ""])
                    last = vids[-1]
                else:
                    docs.append(c.doc(s, e[2]))
                    last = None
            elif e[0] == "text" and last and not last[1] and len(e[1]) > 40:
                last[1] = re.sub(r"^Description:\s*", "", e[1])
        secs.append(
            {
                "title": load(c.dir / "pages" / base / "data.json")["title"],
                "lessons": [c.lesson(s, c.res[s]["title"], c.video(s), docs, t, "Andrew Lo") for s, t in vids],
            }
        )
    rec = []
    for r in rows(c.page("recitations")):
        got = [s for x in r for s in links(x)]
        if got:
            t = max((words(x) for x in r), key=len)
            rec.append(
                c.lesson(
                    got[0],
                    re.sub(r"\s+", " ", re.sub(r"\(?PDF.*", "", t)).strip(" (") or c.res[got[0]]["title"],
                    None,
                    [c.doc(s, "Recitation notes") for s in got],
                )
            )
    secs.append({"title": "Recitations", "lessons": rec})
    ps = [c.doc(slug(e[1]), e[2]) for e in c.page("problem-sets") if e[0] == "link" and slug(e[1])]
    secs.append(
        {"title": "Problem sets", "lessons": [c.lesson("problem-sets", "Problem Sets 1-3, with solutions", None, ps)]}
    )
    D = c.doc
    secs.append(
        {
            "title": "Exams",
            "lessons": [
                c.lesson(
                    "midterm",
                    "Midterm",
                    None,
                    [
                        D("midterm-exam-review-slides", "Review slides"),
                        D("mit15_401f08_midterm", "Midterm exam"),
                        D("mit15_401f08_midterm_sol", "Solutions"),
                    ],
                ),
                c.lesson(
                    "final",
                    "Final exam",
                    None,
                    [
                        D("final-exam-review-slides", "Review slides"),
                        D("mit15_401f08_final", "Final exam"),
                        D("mit15_401f08_final_sol", "Solutions"),
                    ],
                ),
            ],
        }
    )
    s = "8kffg5jaoqc"
    secs.append(
        {
            "title": "Extra",
            "lessons": [
                c.lesson(
                    s,
                    "Andrew Lo on finance, AI and human behavior",
                    c.video(s),
                    [],
                    strip(c.res[s].get("content")),
                    "Chalk Radio podcast",
                )
            ],
        }
    )
    return secs


def c15402(c):
    parts, cur, docs = [], None, {}
    for e in c.page("calendar"):
        if e[0] == "head" and e[2].startswith("Part"):
            cur = {"title": e[2], "rows": []}
            parts.append(cur)
    ev, part = c.page("calendar"), -1
    for i, r in enumerate(rows(ev)):
        t = [words(x) for x in r]
        if t and t[0].startswith("LEC"):
            part += 1
        elif len(t) > 1 and t[0].isdigit():
            parts[part]["rows"].append((int(t[0]), t[1]))
    for page in ("lecture-notes", "assignments"):
        for r in rows(c.page(page)):
            if not r or not words(r[0]).isdigit():
                continue
            for k, x in enumerate(r[2:]):
                for s in links(x):
                    docs.setdefault(int(words(r[0])), []).append(
                        c.doc(
                            s,
                            "Case assignment"
                            if page == "assignments"
                            else ["Lecture notes, section A (Jenter)", "Lecture notes, section B (Lewellen)"][k],
                        )
                    )
    docs[15] = docs[14]  # one set of WACC and APV notes covers both classes
    secs = [
        {
            "title": p["title"],
            "lessons": [
                c.lesson(f"class-{n}", f"{n}. {t}".replace("*", ""), None, docs.get(n, [])) for n, t in p["rows"]
            ],
        }
        for p in parts
    ]
    D = c.doc
    secs.append(
        {
            "title": "Exams",
            "lessons": [
                c.lesson(
                    "midterm",
                    "Practice midterm",
                    None,
                    [D("practicemidterm", "Practice midterm"), D("practicemidtermsoln", "Solutions")],
                ),
                c.lesson(
                    "final",
                    "Practice final",
                    None,
                    [D("final02", "Practice final, 2002"), D("finalsoln02", "Solutions")],
                ),
            ],
        }
    )
    return secs


def secs_of(t):
    p = [float(x) for x in t.replace(",", ".").split(":")]
    return sum(v * 60**i for i, v in enumerate(reversed(p)))


def cues(path):
    out = []
    for block in re.split(r"\n\s*\n", (LIB / path).read_text(errors="replace").replace("\r", "")):
        m = re.search(r"([\d:.,]+)\s*-->\s*([\d:.,]+)[^\n]*\n(.*)", block, re.S)
        if m and (t := re.sub(r"<[^>]+>|\s+", " ", m[3]).strip()):
            out.append([round(secs_of(m[1]), 1), t.replace("&nbsp;", " ").replace("&amp;", "&")])
    return out


def pdf_pages(path):
    app = os.environ.get("COURSEWARE_APP")
    if shutil.which("pdftotext"):
        cmd = ["pdftotext", "-q", str(LIB / path), "-"]
    elif app:  # the app reads PDFs itself, so nothing else has to be installed
        cmd = [app, "--pdf-text", str(LIB / path)]
    else:
        return []
    t = subprocess.run(cmd, capture_output=True).stdout.decode("utf8", "replace")
    return [junk(p) for p in t.split("\f")][:-1]


# ---- any other course ----

NUM = re.compile(r"\b(lecture|lec|session|ses|class|recitation|rec|problem session|quiz)\.?\s*#?(\d+)\b", re.I)
KIND = {"lec": "lecture", "ses": "session", "rec": "recitation"}
number = lambda t: (m := NUM.search(t or "")) and (KIND.get(m[1].lower(), m[1].lower()), int(m[2]))
big = lambda t: (
    {w for w in re.findall(r"[a-z]{4,}", (t or "").lower())}
    - {
        "lecture",
        "notes",
        "slides",
        "part",
        "session",
        "recitation",
        "class",
        "with",
        "from",
        "full",
        "cont",
        "continued",
        "introduction",
    }
)
ANSWER = re.compile(r"[\s,:(-]*\b(with\s+)?(solutions?|answers?|answer key)\b[\s)]*(to|for)?\s*", re.I)


def nav(c):
    """Page paths in the order of MIT's own menu, then any the menu leaves out."""
    found = re.findall(r'href="\./pages/([^"#]+?)/index\.html"', (c.dir / "index.html").read_text(errors="replace"))
    return list(
        dict.fromkeys(
            found
            + sorted(
                p.parent.relative_to(c.dir / "pages").as_posix()
                for p in (c.dir / "pages").rglob("data.json")
                if p.parent != c.dir / "pages"
            )
        )
    )


BARE = re.compile(
    r"\W*(pdf|zip|m|r|py|txt|xlsx?|csv|html?|docx?|pptx?|ps|here|download|link)\b[\W\d.]*(mb|kb)?\W*", re.I
)  # link text that only names a format
LABEL = re.compile(
    r"(problem set|assignment|homework|exam|quiz|midterm|final|lab|chapter|case( study)?|project|unit)\b.*\d", re.I
)
one = lambda h: (lambda t: "" if re.fullmatch(r"files?|materials?|resources?|links?", t) else t[:1].upper() + t[1:])(
    re.sub(r"(?<!note)(?<!slide)(?<=[a-rt-z])s$", "", re.sub(r"\s*#.*", "", h.strip()).lower())
)  # "PROBLEM SETS" -> "Problem set"


def table(ev):
    """Rows that hold links, with the heading of each column: [(headings, cells)]."""
    heads, out = [], []
    for r in rows(ev):
        if any(links(x) for x in r):
            out.append((heads, r))
        elif r and not any(ch.isdigit() for x in r for ch in words(x)):
            heads = [words(x) for x in r]
    return out


def names_in(heads, cells):
    """Each linked file's name: its link text, or for a bare "PDF" the words just before it, or its column's heading."""
    out = {}
    for k, x in enumerate(cells):
        before = ""
        head = heads[k] if k < len(heads) else ""
        for e in x:
            if e[0] == "text":
                before = re.sub(r"[\s(]+$", "", e[-1]).strip(" )(,;") or before
            elif e[0] == "link" and (s := slug(e[1])):
                t = clean(e[2])
                answers = re.search(r"solution|answer", head, re.I)
                out[s] = (
                    t
                    if t and not BARE.fullmatch(t)
                    else before
                    if before and len(before) < 90
                    else "Solutions"
                    if answers
                    else one(head)
                    if head and k
                    else ""
                )
                before = ""
    return out


def rowtitle(heads, cells, names, bare=False):
    """'3. Options' when a row has a number and a topic, else its label ("Problem set 1"), else its first file's name."""
    firsts = [(k, next((e[-1] for e in x if e[0] == "text"), "").strip()) for k, x in enumerate(cells) if not links(x)]
    firsts = [(k, t) for k, t in firsts if t and not t.endswith(":") and not re.match(r"(no|none|n/a)\b", t, re.I)]
    label = next((t for _, t in firsts if LABEL.match(t) and len(t) < 90), None)
    if label:
        return label
    n = next((t for _, t in firsts if re.fullmatch(r"(Lec(ture)?|Ses(sion)?)?\s*#?\d{1,2}[a-z]?", t, re.I)), "")
    topic = max(
        (t for _, t in firsts if t != n and not re.fullmatch(r"[\d/.,\s-]+|(due|handed)\b.*", t, re.I)),
        key=len,
        default="",
    )
    first = next(iter(names.values()), "")
    first = clean(ANSWER.sub(" ", first)) or first
    first = re.sub(r"\s+(questions?|problems)$", "", first, flags=re.I) if re.search(r"\d", first) else first
    if topic and (len(topic) <= 80 or not first):
        return (
            f"Week {n}: "
            if n.isdigit() and heads and re.match(r"weeks?\b", heads[0], re.I)
            else f"{n}. "
            if n.isdigit()
            else f"{n}: "
            if n
            else ""
        ) + (topic if len(topic) <= 110 else topic[:107].rsplit(" ", 1)[0] + "…")
    if not n or re.search(r"\d", first):
        return first
    return f"{first} {n}".strip() if bare else f"{n}. {first}" if n.isdigit() else f"{n}: {first}"


def generic(c):
    title = lambda p: (
        load(c.dir / "pages" / p / "data.json").get("title") or p.rsplit("/", 1)[-1].replace("-", " ").capitalize()
    )
    isvideo = lambda s: s in c.res and c.res[s]["resourcetype"] == "Video"
    secs, placed = [], set()

    def section(t):
        if not secs or secs[-1]["title"] != t:
            secs.append({"title": t, "lessons": []})
        return secs[-1]["lessons"]

    def watch(s, docs=(), name=None):
        placed.add(s)
        return c.lesson(s, name or c.res[s]["title"], c.video(s), docs, strip(c.res[s].get("content")))

    # lectures first
    for g in sorted(glob.glob(str(c.dir / "video_galleries/*/data.json"))):
        d = load(g)
        vs = [
            s
            for s in dict.fromkeys(slug(e[1]) for e in events(d.get("content")) if e[0] == "link")
            if isvideo(s) and s not in placed
        ]
        if vs:
            section(d.get("title") or "Lecture videos").extend([watch(s) for s in vs])
    for p in nav(c):
        if p == "resource-index":
            continue  # only repeats the other pages
        ev = c.page(p)
        vs = [s for s in dict.fromkeys(slug(e[1]) for e in ev if e[0] == "link") if isvideo(s) and s not in placed]
        parent = p.rsplit("/", 1)[0] if "/" in p else None
        alone = not parent and number(title(p))  # a course with a page for each lecture
        name = (
            title(parent)
            if parent and (c.dir / "pages" / parent / "data.json").exists()
            else {"lecture": "Lectures", "recitation": "Recitations"}.get(alone[0], "Sessions")
            if alone
            else title(p)
        )

        def full(s):
            t = re.sub(r"\s*\bvideo$", "", c.res[s]["title"], flags=re.I)
            if number(t) is None or number(t) != number(title(p)):
                return f"{title(p)}: {t}"
            return title(p) if NUM.fullmatch(t) else t

        text = {slug(e[1]): e[2] for e in ev if e[0] == "link"}
        tab = table(ev)
        for h, r in tab:
            text.update({k: v for k, v in names_in(h, r).items() if v})
        fresh = [
            s
            for s in dict.fromkeys(slug(e[1]) for e in ev if e[0] == "link")
            if s and s not in placed and s in c.res and not isvideo(s) and not spoken(c.res[s])
        ]
        if vs:  # a page built around its videos
            docs = [d for d in (c.doc(s, text[s]) for s in fresh) if d]
            placed.update(fresh)
            section(name).extend(
                [
                    watch(
                        s,
                        docs,
                        title(p) if len(vs) == 1 and (parent or alone) else full(s) if parent or alone else None,
                    )
                    for s in vs
                ]
            )
            continue
        groups = []

        def add(key, t, s):
            if s in placed or not (d := c.doc(s, text.get(s))):
                return
            placed.add(s)
            g = next((g for g in groups if g[0] == key), None)
            if not g:
                groups.append(g := [key, t, []])
            if not d["title"] or BARE.fullmatch(d["title"]):
                d["title"] = t if isinstance(key, tuple) else clean(c.res[s]["title"])
            if d["kind"] not in ("pdf", "html"):
                d["title"] = re.sub(r"^[0-9a-f]{32}_", "", Path(d["file"]).name)  # code and data keep their file names
            g[2].append(d)

        if parent and fresh:
            [add("page", title(p), s) for s in fresh]  # a unit's sub-page is one lesson
        for i, (h, r) in enumerate(tab):
            got = [s for x in r for s in links(x) if s in fresh]
            if got:
                t = rowtitle(
                    h,
                    r,
                    {s: text[s] for s in got},
                    all(BARE.fullmatch(e[2]) for x in r for e in x if e[0] == "link" and slug(e[1]) == got[0]),
                ) or title(p)
                [add(("row", i), t, s) for s in got]
        for s in fresh:
            t = clean(text[s])
            t = c.res[s]["title"] if not t or BARE.fullmatch(t) else t
            base = clean(ANSWER.sub(" ", t)) or t
            add(base.lower(), base, s)
        if groups:
            section(name).extend([c.lesson(docs[0]["id"].split("/", 1)[1], t, None, docs) for _, t, docs in groups])
    # MIT often lists one recording twice; leave out copies of what's already placed
    clip = lambda s: (
        c.res[s]["video_metadata"]["youtube_id"],
        c.res[s].get("start_time") or "",
        c.res[s].get("end_time") or "",
    )
    have = {clip(s) for s in placed if isvideo(s)}
    rest = []
    for s in sorted(
        (s for s in c.res if isvideo(s) and s not in placed),
        key=lambda s: [int(x) if x.isdigit() else x for x in re.split(r"(\d+)", c.res[s]["title"])],
    ):
        c.used.add(s)
        if clip(s) not in have:
            have.add(clip(s))
            rest.append(s)
    if rest:
        secs.append({"title": "More videos", "lessons": [watch(s) for s in rest]})
    # lecture notes that no page links to, recognised by their file names
    loose = [
        (int(m[1]), s)
        for s, r in sorted(c.res.items())
        if s not in placed
        and "Lecture Notes" in (r.get("learning_resource_types") or [])
        and not spoken(r)
        and (m := re.search(r"_(?:lec|l)_?0*(\d+)(?=[_.]|$)", Path(r.get("file") or "").stem, re.I))
    ]
    if loose:
        secs.append(
            {
                "title": "Lecture notes",
                "lessons": [
                    c.lesson(s, f"Lecture {n}", None, [c.doc(s, f"Lecture {n} notes")]) for n, s in sorted(loose)
                ],
            }
        )
    pair(secs)
    for s, r in c.res.items():
        if spoken(r):
            c.used.add(s)
    side = re.compile(r"instructor insights|meet the|syllabus|related|about|this course at mit", re.I)
    return sorted((s for s in secs if s["lessons"]), key=lambda s: bool(side.search(s["title"])))  # course matter first


spoken = lambda r: bool(
    re.search(r"\btranscript\b|^3play", (r.get("description") or "") + " " + r["title"], re.I)
    or re.search(r"_[\w-]{11}$|_transcript$", Path(r.get("file") or "").stem[33:] and "_" + Path(r["file"]).stem[33:])
    and r["resourcetype"] == "Document"
    and not r.get("learning_resource_types")
)  # transcripts sit beside their video already


def pair(secs):
    """Put lecture notes beside the recording with the same number, if the numbering clearly matches."""
    film = {}
    for s in secs:
        for l in s["lessons"]:
            if l["video"] and (n := number(l["title"])):
                film.setdefault(n, l)
    for s in secs:
        if any(l["video"] for l in s["lessons"]) or not re.search(
            r"note|slide|recitation|lecture|session|handout", s["title"], re.I
        ):
            continue
        found = []
        for l in s["lessons"]:
            n = number(l["title"]) or next((number(d["title"]) for d in l["docs"] if number(d["title"])), None)
            if not n and (m := re.match(r"(\d+)\. ", l["title"])) and re.search(r"lecture|slide", s["title"], re.I):
                n = ("lecture", int(m[1]))
            if n in film:
                found.append((l, film[n]))
        named = [(big(l["title"]), big(v["title"])) for l, v in found]
        named = [(a, b) for a, b in named if a and b]
        if not found or (named and sum(bool(a & b) for a, b in named) < 0.6 * len(named)):
            continue  # numbered differently: leave the notes in their own section
        for l, v in found:
            v["docs"] += [d for d in l["docs"] if d["file"] not in {x["file"] for x in v["docs"]}]
            s["lessons"].remove(l)


def course(cid):
    """One catalog entry and its searchable passages."""
    c = Course(cid)
    d = load(c.dir / "data.json")
    own = {"18.642": c18642, "15.401": c15401, "15.402": c15402}.get(cid)
    secs = (own or generic)(c)
    rest = [
        x
        for s, r in sorted(c.res.items())
        if s not in c.used
        and r["resourcetype"] in ("Document", "Other")
        and not re.search(r"transcript|captions|[-_](srt|vtt|webvtt)$", s + r["title"], re.I)
        and Path(r.get("file") or "x").suffix not in (".srt", ".vtt", ".webvtt")
        and not re.search(r"^[\w-]{11}\.(pdf|srt|vtt)$", r["title"])
        for x in [c.doc(s)]
        if x
    ]
    for q in secs:  # recordings named by class session, where the titles don't say so
        for l in q["lessons"]:
            if (
                l["video"]
                and not number(l["title"])
                and not re.match(r"\d+\.", l["title"])
                and not re.match(r"Week", q["title"])
                and (m := re.search(r"_ses(\d+)_", l["video"]["file"] or ""))
            ):
                l["when"] = f"Session {int(m[1])}"
        n = [int(l["when"].split()[1]) for l in q["lessons"] if l.get("when")]
        if n:
            q["when"] = f"Session {n[0]}" if len(set(n)) == 1 else f"Sessions {min(n)}\u2013{max(n)}"
    inline = {l["video"][k] for q in secs for l in q["lessons"] if l["video"] for k in ("transcript", "captions")}
    rest = [x for x in rest if x["file"] not in inline]
    if rest:
        secs.append({"title": "Other files", "lessons": [c.lesson("other", "Other files in this course", None, rest)]})
    seen = set()  # ids must be unique within a course
    for l in (l for s in secs for l in s["lessons"]):
        i, k = l["id"], 2
        while l["id"] in seen:
            l["id"] = f"{i}-{k}"
            k += 1
        seen.add(l["id"])
    if own:
        names = [
            ("syllabus", "Syllabus"),
            ("calendar", "Calendar"),
            ("readings", "Readings"),
            ("investment-game", "Investment game"),
            ("group-project", "Group project"),
            ("final-paper", "Final paper"),
            ("instructor-insights", "Instructor insights"),
        ]
    else:
        names = [
            (p, load(c.dir / "pages" / p / "data.json").get("title") or p)
            for p in nav(c)
            if "/" not in p and p != "resource-index"
        ]
    pages = [
        {"title": t, "path": f"{cid}/pages/{p}/index.html"}
        for p, t in names
        if (c.dir / "pages" / p / "index.html").exists()
    ]
    image = next(
        (p for k in ("course_image_metadata",) if (p := c.local((d.get(k) or {}).get("file")))), None
    ) or c.local(d.get("image_src"))
    level = d.get("level")
    level = ", ".join(level) if isinstance(level, list) else str(level or "")
    entry = {
        "id": cid,
        "number": d.get("primary_course_number") or cid,
        "title": d["course_title"],
        "term": f"{d.get('term') or ''} {d.get('year') or ''}".strip(),
        "level": level,
        "site": (d.get("site_url_path") or "").strip("/").rsplit("/", 1)[-1],
        "image": image,
        "instructors": [i.get("title", "").strip() for i in (d.get("instructors") or [])],
        "about": strip(d["course_description_html"]),
        "sections": secs,
        "pages": pages,
        "home": f"{cid}/index.html",
    }
    # everything the package holds should be reachable
    every = [l for s in secs for l in s["lessons"]]
    vids = [l for l in every if l["video"]]
    listed = {x["file"] for l in every for x in l["docs"]} | {
        l["video"][k] for l in vids for k in ("transcript", "captions")
    }
    lost = [
        f.name
        for f in (c.dir / "static_resources").iterdir()
        if not re.search(r"(^|_)[\w-]{11}\.pdf$|transcript", f.name)
        and f.suffix in (".pdf", ".zip", ".csv", ".ipynb", ".Rmd", ".xlsx", ".html")
        and f.name != "index.html"
        and f.relative_to(LIB).as_posix() not in listed
    ]
    lost += [s for s, r in c.res.items() if r["resourcetype"] == "Video" and s not in c.used]
    print(
        f"{cid} {d['course_title']}: {len(secs)} sections, {len(every)} lessons, {len(vids)} videos, {len({x['file'] for l in every for x in l['docs']})} files; not listed: {lost}"
    )
    search = []
    for l in every:
        search.append({"l": l["id"], "x": ". ".join(x for x in (l["title"], l["by"], l["summary"]) if x)})
        if l["video"]:
            cs = cues(l["video"]["captions"]) if l["video"]["captions"] else []
            cs = [
                x for x in cs if l["video"]["start"] <= x[0] <= (l["video"]["end"] or 1e9)
            ]  # several lessons share one recording
            for i in range(0, len(cs), 6):
                search.append({"l": l["id"], "t": cs[i][0], "x": " ".join(x[1] for x in cs[i : i + 6])})
    pdfs = {x["file"]: (l["id"], x["id"]) for l in reversed(every) for x in l["docs"] if x["kind"] == "pdf"}
    pages_of = {}
    with ThreadPoolExecutor(6) as ex:
        for (f, (l, i)), ps in zip(pdfs.items(), ex.map(pdf_pages, pdfs)):
            pages_of[f] = len(ps)
            search += [{"l": l, "d": i, "p": k, "x": t} for k, t in enumerate(ps) if t]
    # How long each lesson takes: the recording's length, or two minutes a page where there's only something to read.
    pace = sorted(
        l["video"]["bytes"] / s
        for l in vids
        if l["video"]["bytes"]
        and l["video"]["captions"]
        and (s := (cues(l["video"]["captions"])[-1:] or [[0]])[0][0]) > 60
        and not l["video"]["end"]
    )  # bytes a second, to size up clips with no captions
    work = re.compile(r"\b(problem set|assignment|homework|case|exam|midterm|quiz|practice)\b|^final\b", re.I)
    counted = {x["file"] for l in vids for x in l["docs"]}
    for l in every:
        if v := l["video"]:
            last = cues(v["captions"])[-1:] if v["captions"] else []
            end = v["end"] or (last[0][0] + 5 if last else v["bytes"] / pace[len(pace) // 2] if pace else 0)
            l["seconds"] = round(max(end - v["start"], 0))
        else:
            own_docs = {x["file"] for x in l["docs"]} - counted
            counted |= own_docs
            n = 120 * sum(pages_of.get(f, 0) for f in own_docs)
            l["seconds"] = max(n, 3600 if work.search(l["title"]) else 600) if l["docs"] else 0
    return entry, search


def save(cat, search):
    for name, data, kw in (("catalog.json", cat, {"indent": 1}), ("search.json", search, {})):
        t = ROOT / (name + ".new")
        t.write_text(json.dumps(data, ensure_ascii=False, **kw))
        t.replace(ROOT / name)  # never leave a half-written file


def main(ids=()):
    old = load(ROOT / "catalog.json") if ids and (ROOT / "catalog.json").exists() else []
    search = load(ROOT / "search.json") if old else []
    was = (
        [x["id"] for x in load(ROOT / "catalog.json")] if (ROOT / "catalog.json").exists() else []
    )  # keep the order courses were added in
    every = ids or sorted(
        (p.parent.name for p in LIB.glob("*/data.json")), key=lambda i: (was.index(i) if i in was else len(was), i)
    )
    for cid in every:
        entry, found = course(cid)
        at = next((i for i, x in enumerate(old) if x["id"] == cid), len(old))
        old[at : at + 1] = [entry]
        search = [x for x in search if x["l"].split("/", 1)[0] != cid] + found
    save(old, search)
    print(len(search), "searchable passages", round((ROOT / "search.json").stat().st_size / 1e6, 1), "MB")


if __name__ == "__main__":
    main(sys.argv[1:])
