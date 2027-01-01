"""Pages to notes, all on this Mac: handwriting, scans or PDFs become Markdown or LaTeX, pictures included.

    transcribe.py read '<json>'                     {"dir", "title", "sub", "format": "md" | "tex", "pdf", "pages": [images], "figures": true,
                                                     "look": "asis" | "clean", "width": 0.8, "whole": false}: writes dir/title.md or .tex (and its PDF)
    transcribe.py build <notes.tex>                 makes the PDF again after an edit
    transcribe.py pdf <note.md> <out.pdf> <vault>   a PDF of a Markdown note
    transcribe.py convert <from> <to> <vault>       Markdown to LaTeX, or back

Layout is found by PP-DocLayoutV3 (Apache 2.0), reading done by GLM-OCR (MIT), typesetting by Tectonic, LaTeX to Markdown by Pandoc.
The two models run on Apple's MLX where it's installed, and otherwise on PyTorch (backend_torch.py).
Prints lines the app reads: "progress 0.4", "status ...", "done", "note ..." and "error ...".
"""

import importlib.util, json, os, re, shutil, subprocess, sys, tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
os.environ.update(
    HF_HOME=str(HERE / "models"), HF_HUB_OFFLINE="1", TRANSFORMERS_OFFLINE="1", TOKENIZERS_PARALLELISM="false"
)
say = lambda *a: print(*a, flush=True)
WINDOWS = os.name == "nt"
if WINDOWS:  # a pipe on Windows isn't UTF-8 unless it's told to be
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")


def program(name):
    """A program setup put beside this file. The Mac finds it by the PATH given to it; Windows has to be told where."""
    if not WINDOWS:
        return name
    here = HERE / f"{name}.exe"
    return str(here) if here.is_file() else shutil.which(name) or name

HEAD = r"""\documentclass[11pt]{article}
\usepackage[a4paper, margin=24mm]{geometry}
\usepackage{amsmath, amssymb, array, booktabs, adjustbox, graphicx}
\usepackage[hidelinks]{hyperref}
\usepackage[skip=7pt, indent=0pt]{parskip}
\usepackage{enumitem}
\setlist{nosep, leftmargin=*}
\allowdisplaybreaks
\begin{document}
"""
SPECIAL = {
    "\\": r"\textbackslash{}",
    "{": r"\{",
    "}": r"\}",
    "%": r"\%",
    "&": r"\&",
    "#": r"\#",
    "_": r"\_",
    "$": r"\$",
    "^": r"\^{}",
    "~": r"\textasciitilde{}",
    "→": r"$\to$",
    "⇒": r"$\Rightarrow$",
    "≤": r"$\le$",
    "≥": r"$\ge$",
    "≠": r"$\ne$",
    "≈": r"$\approx$",
    "∞": r"$\infty$",
    "•": r"$\bullet$",
    "□": r"$\square$",
    "✓": r"$\checkmark$",
}
SPECIAL.update(
    {
        g: f"$\\{n}$"
        for g, n in zip(
            "αβγδεζηθικλμνξπρστυφχψωΓΔΘΛΞΠΣΦΨΩ",
            "alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu nu xi pi rho sigma tau upsilon phi chi psi omega Gamma Delta Theta Lambda Xi Pi Sigma Phi Psi Omega".split(),
        )
    }
)


def words(s):
    """Plain text with inline maths: the maths is kept, everything else is made safe for LaTeX."""
    out = []
    for i, p in enumerate(
        re.split(
            r"(?<!\\)\$((?:(?!\s)(?:\\.|[^$\\])+?(?<!\s)|\s(?:\\.|[^$\\])+?\s))\$(?!\d)",
            s.replace(r"\(", "$").replace(r"\)", "$"),
        )
    ):
        if i % 2:
            out.append(f"${p.strip()}$")
            continue
        p = re.sub(r"!\[[^\]]*\]\([^)]*\)|!\[\[[^\]]*\]\]", "", p)
        p = re.sub(r"\[\[(?:[^\]|]*\|)?([^\]]*)\]\]", r"\1", p).replace("->", "→").replace("=>", "⇒")
        parts = re.split(
            r"(\*\*.+?\*\*|(?<!\*)\*[^*\s][^*]*\*(?!\*)|(?<!\w)_[^_\s][^_]*_(?!\w)|`[^`]+`|==.+?==|~~.+?~~|\[[^\]]*\]\([^)\s]+\)|<https?://[^>\s]+>)",
            p,
        )
        for q in parts:
            if m := re.fullmatch(r"\[([^\]]*)\]\(([^)\s]+)\)", q):
                t, u = words(m[1]), m[2].replace("%", r"\%").replace("#", r"\#").replace("&", r"\&").replace("_", r"\_")
                out.append(f"\\href{{{u}}}{{{t}}}" if re.match(r"(https?|mailto):", u) else t)
                continue
            if m := re.fullmatch(r"<(https?://[^>]+)>", q):
                out.append(r"\url{" + m[1].replace("%", r"\%").replace("#", r"\#") + "}")
                continue
            if len(q) > 4 and q[:2] == q[-2:] and q[:2] in ("==", "~~"):
                out.append(words(q[2:-2]) if q[0] == "~" else r"\textbf{" + words(q[2:-2]) + "}")
                continue
            if len(q) > 2 and q[0] == q[-1] == "_":
                q = "*" + q[1:-1] + "*"
            safe = lambda x: "".join(SPECIAL.get(c, c) for c in x)
            if q.startswith("**") and q.endswith("**") and len(q) > 4:
                out.append(r"\textbf{" + safe(q[2:-2]) + "}")
            elif q.startswith("*") and q.endswith("*") and len(q) > 2:
                out.append(r"\emph{" + safe(q[1:-1]) + "}")
            elif q.startswith("`") and q.endswith("`") and len(q) > 2:
                out.append(r"\texttt{" + safe(q[1:-1]) + "}")
            else:
                out.append(safe(q))
    return re.sub(r'(^|[\s(])"', r"\1``", "".join(out)).replace('"', "''")


# Roughly how wide a formula prints, so that only the long ones are shrunk to the page.
wide = lambda b: (
    len(
        re.sub(
            r"\\[a-zA-Z]+|[{}^_&\\ ]",
            lambda m: "x" if len(m[0]) > 1 else "",
            re.sub(
                r"\\(left|right|mathbb|mathcal|mathbf|mathrm|text|hat|bar|tilde|displaystyle|sqrt|big|Big)\b",
                "",
                re.sub(r"\\d?frac\{([^{}]*)\}\{([^{}]*)\}", lambda m: max(m[1], m[2], key=len), b),
            ),
        )
    )
    > 78
    and "\\tag" not in b
)
fit = lambda b: "\\adjustbox{max width=\\linewidth}{$\\displaystyle\n" + b + "\n$}"


def display(blocks):
    """Display formulas; a run of steps that each start with a relation is lined up on it."""
    rel = r"\s*(=|<|>|\\(?:leq?|geq?|approx|sim|equiv|propto|Rightarrow|implies|iff|to|le|ge|neq?)\b)"
    tag = lambda b: re.sub(r"\\tag\*?\{([^}]*)\}", r"\\tag{\1}", b.strip())
    blocks = [tag(b) for b in blocks if b.strip()]
    if (
        len(blocks) > 1
        and all(re.match(rel, b) for b in blocks[1:])
        and not any("\\\\" in b or "&" in b or "\\begin" in b for b in blocks)
    ):
        first = blocks[0]
        depth = 0
        cut = None
        for m in re.finditer(r"\\left|\\right|[{}()\[\]]|=|\\leq?\b|\\geq?\b|\\approx\b", first):
            t = m[0]
            if t in "{([":
                depth += 1
            elif t in "})]":
                depth -= 1
            elif depth == 0 and not t.startswith((r"\left", r"\right")) or (depth == 0 and t in (r"\le", r"\leq")):
                cut = m.start()
                break
        first = first if cut is None else first[:cut] + "&" + first[cut:]
        rows = " \\\\\n".join([first if cut is not None else "&" + first] + ["&" + b for b in blocks[1:]])
        return (
            "\\[\n" + fit("\\begin{aligned}\n" + rows + "\n\\end{aligned}") + "\n\\]"
            if any(map(wide, blocks))
            else "\\begin{align*}\n" + rows + "\n\\end{align*}"
        )
    return "\n".join("\\[\n" + (fit(b) if wide(b) else b) + "\n\\]" for b in blocks)


def table(rows):
    n = max(len(r) for r in rows)
    line = lambda r: " & ".join(words(c.strip()) for c in r + [""] * (n - len(r))) + r" \\"
    return (
        "\\begin{center}\n\\begin{tabular}{"
        + "l" * n
        + "}\n\\toprule\n"
        + line(rows[0])
        + "\n\\midrule\n"
        + "\n".join(map(line, rows[1:]))
        + "\n\\bottomrule\n\\end{tabular}\n\\end{center}"
    )


WIDTH = 0.8


def picture(path, caption=""):
    return (
        "\\begin{center}\n\\includegraphics[width="
        + f"{WIDTH:g}"
        + "\\linewidth, height=0.45\\textheight, keepaspectratio]{"
        + path
        + "}"
        + ("\\\\[4pt]\n{\\small " + words(caption) + "}" if caption else "")
        + "\n\\end{center}"
    )


ITEM = re.compile(r"(\s*)(?:(\d{1,3})[.)]|[-*+•])\s+(.*)")


def lists(L, i):
    """A list, nested by its indentation, from line i: (LaTeX, next line)."""
    m = ITEM.match(L[i])
    depth = len(m[1].expandtabs(4))
    num = bool(m[2])
    kind = "enumerate" if num else "itemize"
    out = ["\\begin{" + kind + "}" + (f"[start={m[2]}]" if num and m[2] != "1" else "")]
    while i < len(L):
        if not L[i].strip():
            n = ITEM.match(L[i + 1]) if i + 1 < len(L) else None
            if n and (len(n[1].expandtabs(4)) > depth or len(n[1].expandtabs(4)) == depth and bool(n[2]) == num):
                i += 1
                continue
            break
        m = ITEM.match(L[i])
        if m:
            d = len(m[1].expandtabs(4))
            if d > depth + 1 and len(out) > 1 and len(out[0]) and depth < 12:
                t, i = lists(L, i)
                out.append(t)
                continue
            if d < depth - 1 or bool(m[2]) != num and d <= depth + 1:
                break
            t = m[3]
            box = ""
            if c := re.match(r"\[([ xX])\]\s+(.*)", t):
                box, t = ("[$\\square$] " if c[1] == " " else "[$\\boxtimes$] "), c[2]
            out.append("  \\item" + (box or " ") + words(t))
            i += 1
        elif L[i].startswith((" ", "\t")) and not L[i].strip().startswith(("#", "|", "```")):
            out.append("  " + words(L[i].strip()))
            i += 1
        else:
            break
    return "\n".join(out + ["\\end{" + kind + "}"]), i


def latex(md):
    """Markdown with LaTeX maths, as the reader and the notes editor write it, to a LaTeX body."""
    md = md.replace("\r", "")
    code = []

    def keep(m):
        code.append(m[2])
        return f"\n\n@@CODE{len(code) - 1}@@\n\n"

    md = re.sub(r"(?ms)^(```+|~~~+)[^\n]*\n(.*?)^\1\s*$", keep, md)
    md = re.sub(r"(?s)\\\[(.+?)\\\]", r"$$\1$$", md)
    out = []

    def html(m):
        return (
            "\n\n"
            + "\n".join(
                "|"
                + "|".join(
                    re.sub(r"<[^>]+>", "", c).replace("|", "/").replace("\n", " ")
                    for c in re.findall(r"(?is)<t[dh][^>]*>(.*?)</t[dh]>", r)
                )
                + "|"
                for r in re.findall(r"(?is)<tr[^>]*>(.*?)</tr>", m[0])
            )
            + "\n\n"
        )

    md = re.sub(r"(?is)<table.*?</table>", html, md)
    md = re.sub(r"<br\s*/?>", "\n", md)
    chunks = re.split(r"(?s)(\$\$.+?\$\$)", md)
    run = []

    def flush():
        if run:
            out.append(display(run))
            run.clear()

    for c in chunks:
        if c.startswith("$$") and c.endswith("$$") and len(c) > 4:
            run.append(re.sub(r"(?m)^\s*>\s?", "", c[2:-2]))
            continue
        if not c.strip():
            continue
        flush()
        L = c.strip("\n").split("\n")
        i = 0
        while i < len(L):
            l = L[i].rstrip()
            s = l.strip()
            if not s:
                out.append("")
                i += 1
                continue
            if m := re.fullmatch(r"@@CODE(\d+)@@", s):
                out.append(
                    "\\begin{verbatim}\n"
                    + code[int(m[1])].rstrip("\n").replace("\\end{verbatim}", "\\end {verbatim}")
                    + "\n\\end{verbatim}"
                )
                i += 1
                continue
            if m := re.match(r"(#{1,6})\s+(.*?)\s*#*$", s):
                out.append(
                    ("\\section*{", "\\subsection*{", "\\subsubsection*{")[min(len(m[1]), 3) - 1] + words(m[2]) + "}"
                )
                i += 1
                continue
            if re.fullmatch(r"[-*_]{3,}", s):
                out.append(r"\medskip\hrule\medskip")
                i += 1
                continue
            if m := re.fullmatch(
                r"!\[([^\]]*)\]\(<?([^)>]+?)>?(?:\s+\"([^\"]*)\")?\)|!\[\[([^\]|]+)(?:\|[^\]]*)?\]\]", s
            ):
                path, cap = (m[2] or m[4]).strip(), m[3] or (m[1] if m[1] and not re.fullmatch(r"[\d.]+", m[1]) else "")
                j = i + 1
                while j < len(L) and not L[j].strip():
                    j += 1
                if j < len(L) and (k := re.fullmatch(r"\*([^*].*[^*])\*", L[j].strip())):
                    cap, i = k[1], j  # an italic line under a picture is its caption
                out.append("\n" + picture(path, cap) + "\n")
                i += 1
                continue
            if s.startswith("|") and s.count("|") > 1:
                rows = []
                while i < len(L) and L[i].strip().startswith("|"):
                    r = L[i].strip().strip("|").split("|")
                    i += 1
                    if not all(re.fullmatch(r"\s*:?-{2,}:?\s*", x) for x in r):
                        rows.append(r)
                if rows:
                    out.append(table(rows))
                continue
            if s.startswith(">"):
                q = []
                while i < len(L) and L[i].strip().startswith(">"):
                    q.append(re.sub(r"^\s*>\s?", "", L[i]))
                    i += 1
                if m := re.match(r"\[!(\w+)\][+-]?\s*(.*)", q[0]):
                    q[0] = f"**{m[2] or m[1].capitalize()}**\n"
                out.append("\\begin{quote}\n" + latex("\n".join(q)) + "\n\\end{quote}")
                continue
            if ITEM.match(l):
                t, i = lists(L, i)
                out.append(t)
                continue
            out.append(words(s))
            i += 1
    flush()
    return "\n".join(out).strip()


# an equation's number, read as a line of its own, goes back beside the equation
numbered = lambda t: re.sub(r"(?<!\$\})\n\\\]\s*\n\((\d+[a-z]?)\)[ .]*(?=\n|$)", lambda m: f"\\tag{{{m[1]}}}\n\\]", t)


def once(s):
    """Small models sometimes get stuck repeating a line; keep the first few."""
    L, out, k = s.split("\n"), [], 0
    for l in L:
        k = k + 1 if out and l.strip() and l == out[-1] else 0
        if k < 3:
            out.append(l)
    return "\n".join(out)


MATH = re.compile(r"(?s)\\\[.*?\\\]|\\begin\{(align\*|tabular)\}.*?\\end\{\1\}|(?<!\\)\$[^$]+\$")
typed = lambda m: (
    r"\texttt{" + "".join(SPECIAL.get(c, c) if c in "\\{}%&#_$^~" else c for c in re.sub(r"\s+", " ", m).strip()) + "}"
)


def typeset(tex, src):
    """One run of Tectonic: (worked, line number of the problem or None, what it said)."""
    work = tex.with_name(".build.tex")
    work.write_text(src, encoding="utf-8", newline="\n")
    r = subprocess.run(
        [program("tectonic"), "--untrusted", "--chatter", "minimal", "--outdir", str(tex.parent), str(work)],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=300 if WINDOWS else 120,  # the first PDF on a PC fetches Tectonic's files
        cwd=str(tex.parent),
        env=None
        if WINDOWS
        else dict(os.environ, PATH=f"{os.path.dirname(os.path.abspath(__file__))}:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"),
    )
    if r.returncode == 0:
        work.with_suffix(".pdf").replace(tex.with_suffix(".pdf"))
        return True, None, ""
    t = r.stderr + r.stdout
    m = re.search(r"\.build\.tex:(\d+): (.+)", t)
    n = re.search(r"error: !?\s*(.+)", t)
    return False, int(m[1]) if m else None, (m[2] if m else n[1] if n else "The PDF couldn't be made.").strip()[:200]


def build(tex, mend=False):
    """Typeset the notes. When they've just been read, a formula that can't be typeset is shown as typed instead of losing
    the whole PDF; after someone's own edit, the problem is reported and the last good PDF stays."""
    tex = Path(tex).resolve()
    src = tex.read_text(encoding="utf-8")
    bad = 0
    try:
        while True:
            ok, line, why = typeset(tex, src)
            if ok:
                break
            if not mend or bad >= 12:
                return say("error " + (f"Line {line}: " if line else "") + why)
            # find the first formula without which everything before it works
            F = list(MATH.finditer(src))
            lo, hi = 0, len(F)

            def upto(k):
                out, at = [], 0
                for m in F[k:]:
                    out += [src[at : m.start()], "x"]
                    at = m.end()
                return "".join(out) + src[at:]

            if not F or not typeset(tex, upto(0))[0]:
                return say("error " + why)
            while hi - lo > 1:
                mid = (lo + hi) // 2
                lo, hi = (mid, hi) if typeset(tex, upto(mid))[0] else (lo, mid)
            m = F[hi - 1]
            src = src[: m.start()] + typed(m[0]) + src[m.end() :]
            bad += 1
            tex.write_text(src, encoding="utf-8", newline="\n")
        if bad:
            say(
                f"note {bad} formula{'s' if bad > 1 else ''} couldn't be typeset, so {'they are' if bad > 1 else 'it is'} shown as typed. You can correct {'them' if bad > 1 else 'it'} in the LaTeX."
            )
        return True
    except FileNotFoundError:
        say("error Tectonic, which makes the PDF, isn't installed.")
    except subprocess.TimeoutExpired:
        say("error Making the PDF took too long, so it was stopped.")
    finally:
        for f in tex.parent.glob(".build.*"):
            f.unlink(missing_ok=True)


# ---- reading pages

TEXT = {
    "abstract",
    "text",
    "content",
    "reference",
    "reference_content",
    "footnote",
    "vision_footnote",
    "aside_text",
    "algorithm",
}
SKIP = {"header", "footer", "number", "seal"}
area = lambda b: max(0, b[2] - b[0]) * max(0, b[3] - b[1])
both = lambda a, b: area((max(a[0], b[0]), max(a[1], b[1]), min(a[2], b[2]), min(a[3], b[3])))
join = lambda a, b: (min(a[0], b[0]), min(a[1], b[1]), max(a[2], b[2]), max(a[3], b[3]))


class Page:
    """One page: its picture, and where possible the PDF page behind it, for sharper crops."""

    def __init__(self, im, pdf=None):
        self.im, self.pdf = im, pdf

    def crop(self, b, pad=0):
        w, h = self.im.size
        return self.im.crop(
            (max(0, int(b[0] - pad)), max(0, int(b[1] - pad)), min(w, int(b[2] + pad)), min(h, int(b[3] + pad)))
        )

    def sharp(self, b):
        """The same piece at the best resolution the PDF has to offer."""
        if self.pdf is None:
            return self.crop(b, 4)
        import pypdfium2.raw as raw

        k = self.im.width / self.pdf.get_width()
        scale = 300 / 72
        for o in self.pdf.get_objects(
            filter=[raw.FPDF_PAGEOBJ_IMAGE], max_depth=3
        ):  # a photo in the PDF: as many pixels as it really has
            try:
                l, bo, r, t = o.get_bounds()
                px = o.get_size()[0]
            except Exception:
                continue
            H = self.pdf.get_height()
            q = (l * k, (H - t) * k, r * k, (H - bo) * k)
            if both(q, b) > 0.5 * area(b) and r > l:
                scale = max(2.0, min(8.0, px / (r - l)))
        scale = min(scale, 3600 / max(1, (b[2] - b[0]) / k))
        z = scale / k
        im = self.pdf.render(scale=scale).to_pil().convert("RGB")
        p = 3
        return im.crop(
            (
                max(0, int((b[0] - p) * z)),
                max(0, int((b[1] - p) * z)),
                min(im.width, int((b[2] + p) * z)),
                min(im.height, int((b[3] + p) * z)),
            )
        )


def tidy(t):
    """The reader spaces out what's inside formulas ("1 2", "c m"); close that up, and trim the dollar signs."""

    def maths(m):
        q = m[2]
        for _ in range(8):
            q = re.sub(r"(?<![_^])(\d) (?=\d)", r"\1", q)
        q = re.sub(r"(\d) ?\. ?(\d)", r"\1.\2", q)
        q = re.sub(
            r"\\(mathrm|text|mathbf|operatorname|mathit)\s*\{([^{}]*)\}",
            lambda g: "\\" + g[1] + "{" + re.sub(r"(?<=\b\w) (?=\w\b)", "", g[2]).strip() + "}",
            q,
        )
        q = re.sub(r" ?([_^]) ?", r"\1", q)
        q = re.sub(r"\{ +", "{", q)
        q = re.sub(r" +\}", "}", q)
        q = re.sub(r"\\(frac|sqrt|hat|bar|vec|tilde|mathrm) \{", r"\\\1{", q)
        return m[1] + (q.strip() if m[1] == "$" else q) + m[3]

    t = re.sub(r"\$\s*\\textcircled\s*\{\s*([cCrR])\s*\}\s*\$", lambda m: "©" if m[1] in "cC" else "®", t)
    t = re.sub(r"(?s)(\$\$)(.+?)(\$\$)", maths, t)
    return re.sub(r"(?<![\\$])(\$)(?!\$)((?:(?!\s)(?:\\.|[^$\\])+?(?<!\s)|\s(?:\\.|[^$\\])+?\s))(\$)(?!\d)", maths, t)


def regions(layout, im):
    w, h = im.size
    R = []
    for r in sorted(layout.detect(im, conf=0.35), key=lambda r: r["reading_order"]):
        y0, x0, y1, x1 = r["bbox"]
        R.append(
            dict(kind=r["label"], score=r["score"], box=(x0 * w / 1000, y0 * h / 1000, x1 * w / 1000, y1 * h / 1000))
        )
    return R


def figures(R, size):
    """Pictures and charts; panels that sit close together, with their little labels, become one figure."""
    w, h = size
    F = [
        dict(box=r["box"], n=i)
        for i, r in enumerate(R)
        if r["kind"] in ("image", "chart") and r["score"] >= 0.45 and area(r["box"]) > 0.004 * w * h
    ]
    near = lambda a, b: both((a[0] - 0.022 * w, a[1] - 0.022 * h, a[2] + 0.022 * w, a[3] + 0.022 * h), b) > 0
    go = True
    while go:
        go = False
        for a in F:
            for b in F:
                if a is not b and near(a["box"], b["box"]):
                    a["box"], a["n"] = join(a["box"], b["box"]), min(a["n"], b["n"])
                    F.remove(b)
                    go = True
                    break
            if go:
                break
    for f in F:  # a label printed on or right against the panels belongs to the picture, unless it's the caption
        for r in R:
            if r["kind"] == "figure_title" and both(r["box"], f["box"]) > 0.5 * area(r["box"]):
                f["box"] = join(f["box"], r["box"])
    return F


def darkness(im):
    """Where there's ink: darker than the paper around it. A small mask, and how it maps back."""
    import cv2, numpy as np

    g = cv2.cvtColor(np.asarray(im), cv2.COLOR_RGB2GRAY)
    k = 900 / max(g.shape)
    g = cv2.resize(g, None, fx=k, fy=k, interpolation=cv2.INTER_AREA)
    return (cv2.medianBlur(g, 41).astype(int) - g > 28), k


def clean(im):
    """Evens out the light and whitens the paper, keeping the colours of the ink."""
    import cv2, numpy as np
    from PIL import Image

    a = np.asarray(im).astype(np.float32)
    k = max(31, int(max(im.size) / 12) | 1)
    small = cv2.resize(a, None, fx=0.25, fy=0.25)
    paper = cv2.GaussianBlur(
        cv2.morphologyEx(small, cv2.MORPH_CLOSE, np.ones((max(5, k // 8),) * 2)), (0, 0), max(3, k / 10)
    )
    a = a / np.maximum(cv2.resize(paper, (a.shape[1], a.shape[0])), 1) * 255
    return Image.fromarray((255 - np.clip((255 - a - 22) * 1.35, 0, 255)).astype(np.uint8))


def mlx_models():
    """The two models on Apple's MLX: something with .detect(picture, conf), and a function that reads a picture."""
    import mlx.core as mx
    from mlx_vlm import load, generate
    from mlx_vlm.prompt_utils import apply_chat_template
    from mlx_vlm.utils import get_model_path, load_model

    layout = load_model(get_model_path("HashNuke/pp-doclayout-v3-mlx"))
    layout.eval()
    model, proc = load("mlx-community/GLM-OCR-8bit")
    mx.set_cache_limit(400 * 1024 * 1024)
    asks = {
        k: apply_chat_template(proc, model.config, f"{k} Recognition:", num_images=1)
        for k in ("Text", "Formula", "Table")
    }

    def ask(im, kind):
        with tempfile.NamedTemporaryFile(suffix=".png") as f:
            im.save(f.name)
            r = generate(model, proc, asks[kind], [f.name], max_tokens=4096, temperature=0.0, verbose=False)
        return getattr(r, "text", str(r))

    return layout, ask


def models():
    """MLX where it's installed (a Mac), PyTorch everywhere else. COURSEWARE_BACKEND=torch picks PyTorch for testing."""
    if os.environ.get("COURSEWARE_BACKEND") != "torch" and importlib.util.find_spec("mlx_vlm"):
        return mlx_models()
    import backend_torch

    return backend_torch.load(say)


def read(o):
    global WIDTH
    from PIL import Image

    say("status Getting ready")
    import pypdfium2

    home = Path(o["dir"])
    title = o["title"]
    tex = o.get("format") == "tex"
    WIDTH = float(o.get("width", 0.8))
    figs = o.get("figures", True)
    shots = home / "pictures"
    layout, ask = models()

    def see(im, kind="Text"):
        if min(im.size) < 12:
            return ""
        if max(im.size) < 64 or min(im.size) < 28:
            b = Image.new("RGB", (max(im.width, 64) + 24, max(im.height, 28) + 24), "white")
            b.paste(im, (12, 12))
            im = b
        t = tidy(once(ask(im, kind)).strip())
        return re.sub(r"^```\w*\n|\n```$", "", t)

    doc = pypdfium2.PdfDocument(o["pdf"]) if o.get("pdf") else None
    photos = o.get("pages") or []
    total = len(photos) or len(doc)
    blocks = []
    count = 0
    new = Path(tempfile.mkdtemp(prefix="pictures-"))

    def keep(pg, b, i):
        nonlocal count
        im = pg.im if o.get("whole") else pg.sharp(b)
        im = clean(im) if o.get("look") == "clean" else im
        count += 1
        n = f"page-{i + 1}-{count}"
        photo = len(im.resize((64, 64)).getcolors(4096) or range(4096)) > 1500 and o.get("look") != "clean"
        if max(im.size) > 2600:
            im.thumbnail((2600, 2600))
        n += ".jpg" if photo else ".png"
        im.save(new / n, **(dict(quality=90) if photo else dict(optimize=True)))
        return f"![](pictures/{n})"

    for i in range(total):
        say(f"status Reading page {i + 1} of {total}")
        part = lambda f: say(f"progress {(i + f) / (total + 0.4):.3f}")
        part(0.03)
        pdf = doc[i] if doc is not None and i < len(doc) else None
        im = (
            Image.open(photos[i]).convert("RGB")
            if photos
            else pdf.render(scale=2000 / max(pdf.get_width(), pdf.get_height())).to_pil().convert("RGB")
        )
        pg = Page(im, pdf if not photos else None)
        R = regions(layout, im)
        F = figures(R, im.size) if figs else []
        w, h = im.size
        out = []
        solid = [r for r in R if r["kind"] in TEXT | {"paragraph_title", "doc_title"}]
        ink, k = darkness(im)
        loose = ink.copy()
        for r in R:
            x0, y0, x1, y1 = (int(v * k) for v in r["box"])
            loose[max(0, y0 - 5) : y1 + 6, max(0, x0 - 5) : x1 + 6] = False
        printed = (
            not photos
            and len(solid) >= 3
            and sum(r["score"] for r in solid) / len(solid) > 0.84
            and loose.sum() < 0.12 * max(1, ink.sum())
        )
        if os.environ.get("TELL"):
            say(
                "note page",
                i + 1,
                "solid",
                len(solid),
                "score",
                round(sum(r["score"] for r in solid) / max(1, len(solid)), 3),
                "loose",
                round(float(loose.sum() / max(1, ink.sum())), 3),
                "printed",
                printed,
            )
        inside = lambda r: next((f for f in F if both(r["box"], f["box"]) > 0.6 * area(r["box"])), None)
        if printed:  # print: read each piece by itself, in order, leaving out running heads and page numbers
            big = [r for r in R if r["kind"] not in SKIP and not inside(r)]
            big = [
                r
                for r in big
                if not (
                    r["kind"] == "formula"
                    and any(
                        q is not r
                        and q["kind"] in TEXT | {"figure_title"}
                        and both(r["box"], q["box"]) > 0.5 * area(r["box"])
                        for q in big
                    )
                )
            ]
            todo = [(f["n"], "figure", f["box"]) for f in F] + [(R.index(r), r["kind"], r["box"]) for r in big]
            todo.sort(key=lambda t: t[0])
            for j, (_, kind, b) in enumerate(todo):
                part(0.05 + 0.93 * j / len(todo))
                if kind == "figure":
                    out.append(("figure", keep(pg, b, i)))
                elif kind in ("image", "chart"):
                    continue
                elif kind == "formula":
                    t = re.sub(
                        r"^\$+|\$+$|^\\\[|\\\]$",
                        "",
                        tidy(
                            "$$" + re.sub(r"^\\[|\\]$", "", see(pg.crop(b, 6), "Formula").strip().strip("$")) + "$$"
                        ).strip("$"),
                    ).strip()
                    if t:
                        out.append(("formula", "$$\n" + t + "\n$$"))
                elif kind == "formula_number":
                    n = re.sub(r"[^\w.]", "", see(pg.crop(b, 6)))
                    q = next((x for x in reversed(out) if x[0] == "formula"), None)
                    if n and q and len(n) < 8 and "\\tag" not in q[1]:
                        out[out.index(q)] = ("formula", q[1].replace("\n$$", f" \\tag{{{n}}}\n$$"))
                elif kind == "table":
                    out.append(("table", see(pg.crop(b, 6), "Table")))
                else:
                    t = re.sub(r"^#+\s*", "", see(pg.crop(b, 6)))
                    t = t if kind in ("algorithm", "content") else re.sub(r"(?<![$\n])\n(?![\n$|#-])", " ", t)
                    out.append((kind, t))
        else:  # handwriting: read it whole, or in bands above and below each drawing, so nothing is missed
            bands, top = [], 0
            for f in sorted(F, key=lambda f: f["box"][1]):
                b = f["box"]
                beside = any(
                    r["kind"] not in ("image", "chart")
                    and not inside(r)
                    and min(r["box"][3], b[3]) - max(r["box"][1], b[1]) > 0.5 * (r["box"][3] - r["box"][1])
                    for r in R
                )
                cut = b[3] if beside else b[1]
                if cut > top + 20:
                    bands.append(("text", top, cut))
                bands.append(("figure", b))
                top = max(top, b[3])
            if h > top + 20:
                bands.append(("text", top, h))
            blank = im.copy()
            for f in F:
                blank.paste(
                    im.getpixel((min(w - 1, max(0, int(f["box"][0]) - 6)), int((f["box"][1] + f["box"][3]) / 2))),
                    tuple(int(v) for v in f["box"]),
                )
            for j, b in enumerate(bands):
                part(0.05 + 0.93 * j / len(bands))
                if b[0] == "figure":
                    out.append(("figure", keep(pg, b[1], i)))
                    continue
                y0, y1 = int(b[1]), int(b[2])
                rows = ink[int(y0 * k) : int(y1 * k)]
                if rows.size and rows.sum() > 12:
                    out.append(("loose", see(blank.crop((0, y0, w, y1)) if F else im)))
        blocks.append(out)
        part(1)
    say("status Putting it together")
    md = compose(blocks)
    home.mkdir(parents=True, exist_ok=True)
    if count:
        shutil.rmtree(shots, ignore_errors=True)
        if shots.exists():  # Windows: something still had a picture open
            shutil.copytree(new, shots, dirs_exist_ok=True)
            shutil.rmtree(new, ignore_errors=True)
        else:
            shutil.move(str(new), shots)
    else:
        shutil.rmtree(new, ignore_errors=True)
    if count:
        say(f"note {count} picture{'s' if count > 1 else ''} brought across from the pages.")
    if not tex:
        (home / f"{title}.md.new").write_text(md + "\n", encoding="utf-8", newline="\n")
        return True
    f = home / f"{title}.tex"
    f.write_text(
        HEAD
        + "{\\Large\\bfseries "
        + words(title)
        + "}"
        + ("\\\\[2pt]\n{\\small " + words(o["sub"]) + "}" if o.get("sub") else "")
        + "\n\n\\medskip\n\n"
        + numbered(latex(md))
        + "\n\n\\end{document}\n",
        encoding="utf-8",
        newline="\n",
    )
    say("status Making the PDF")
    return build(f, True)


def compose(pages):
    """The pieces of every page as one Markdown text: paragraphs that run over a column or page are joined, captions go under their pictures."""
    flat = [list(b) for p in pages for b in p if b[1].strip()]
    out = []
    for kind, t in flat:
        t = t.strip()
        if kind == "doc_title":
            out.append([kind, "# " + t.replace("\n", " ")])
            continue
        if kind == "paragraph_title":
            n = re.match(r"(\d+(?:\.\d+)*)", t)
            out.append([kind, "#" * min(4, 2 + (n[1].count(".") if n else 0)) + " " + t.replace("\n", " ")])
            continue
        if kind == "figure_title":
            near = next((x for x in reversed(out[-3:]) if x[0] == "figure" and x[1].count("\n") == 0), None)
            cap = "*" + t.replace("\n", " ").replace("*", "") + "*"
            if near and re.match(r"(?i)(fig|chart|plate|scheme|image|photo|diagram)", t):
                near[1] += "\n\n" + cap
            else:
                out.append([kind, cap])
            continue
        last = next((x for x in reversed(out) if x[0] not in ("figure", "figure_title", "footnote")), None)
        if (
            kind == "text"
            and last
            and last[0] == "text"
            and re.search(r"[\w,;)$-]$", last[1])
            and re.match(r"[a-z($]", t)
        ):
            last[1] = (last[1][:-1] if re.search(r"[a-z]-$", last[1]) else last[1] + " ") + t
            continue
        out.append([kind, t])
    return re.sub(r"(?:\n\s*[-*_]{3,}\s*)+$", "", "\n\n".join(x[1] for x in out))


# ---- between formats


def body(md):
    return re.sub(r"(?s)\A---\n.*?\n---\n", "", Path(md).read_text(encoding="utf-8"))


def gather(md, home, vault, into):
    """Copies a note's pictures next to the LaTeX and points to the copies; anything that isn't a picture it can use is left out."""
    from urllib.parse import unquote

    n = 0

    def one(m):
        nonlocal n
        u = unquote((m[2] or m[3]).strip())
        f = next((p for p in (home / u, vault / u) if p.is_file()), None) if not re.match(r"\w+:", u) else None
        if f is None or not any(Path(os.path.realpath(f)).is_relative_to(os.path.realpath(r)) for r in (home, vault)):
            return f"*[Picture: {Path(u).name}]*"
        from PIL import Image

        try:
            im = Image.open(f)
            im.load()
        except Exception:
            return f"*[Picture: {Path(u).name}]*"
        n += 1
        into.mkdir(parents=True, exist_ok=True)
        q = into / (
            f"{n}-" + re.sub(r"[^\w-]", "-", f.stem) + (".jpg" if f.suffix.lower() in (".jpg", ".jpeg") else ".png")
        )
        turned = im.getexif().get(274, 1) != 1
        if f.suffix.lower() in (".jpg", ".jpeg", ".png") and not turned:
            shutil.copyfile(f, q)
        elif q.suffix == ".jpg":
            from PIL import ImageOps

            ImageOps.exif_transpose(im).convert("RGB").save(q, quality=92)
        else:
            im.convert("RGBA").save(q)
        return f"![{m[1] or ''}]({into.name}/{q.name})"

    return re.sub(
        r"!\[([^\]]*)\]\(<?([^)>\s]+(?: [^)>\"]+)*)>?(?:\s+\"[^\"]*\")?\)|!\[\[([^\]|]+)(?:\|[^\]]*)?\]\]", one, md
    )


def whole(title, md):
    return (
        HEAD
        + "{\\Large\\bfseries "
        + words(title)
        + "}\n\n\\medskip\n\n"
        + numbered(latex(md))
        + "\n\n\\end{document}\n"
    )


def pdf(note, out, vault):
    note, out = Path(note), Path(out)
    with tempfile.TemporaryDirectory() as d:
        t = Path(d) / "note.tex"
        t.write_text(
            whole(note.stem, gather(body(note), note.parent, Path(vault), Path(d) / "pictures")), encoding="utf-8"
        )
        if not build(t, True):
            return False
        out.parent.mkdir(parents=True, exist_ok=True)
        shutil.move(str(t.with_suffix(".pdf")), out)
        return True


def convert(a, b, vault):
    a, b = Path(a).resolve(), Path(b).resolve()
    if a.suffix == ".md":
        b.write_text(
            whole(b.stem, gather(body(a), a.parent, Path(vault), b.parent / "pictures")), encoding="utf-8"
        )
        return build(b, True)
    src = a.read_text(encoding="utf-8")
    src = re.sub(r"\\adjustbox\{[^}]*\}\{\$\\displaystyle\s*(.*?)\s*\$\}", lambda m: m[1], src, flags=re.S)
    src = re.sub(
        r"(?s)(\\begin\{document\}\s*)\{\\Large\\bfseries .*?\}\s*(?:\\\\\[2pt\]\s*\{\\small .*?\}\s*)?\\medskip",
        r"\1",
        src,
    )
    md = subprocess.run(
        [
            str(HERE / "pandoc"),
            "-f",
            "latex",
            "-t",
            "markdown-raw_html-raw_tex-raw_attribute-fenced_divs-bracketed_spans-header_attributes-simple_tables-multiline_tables-grid_tables-implicit_figures-link_attributes-smart+pipe_tables+tex_math_dollars+hard_line_breaks",
            "--wrap=none",
            "--sandbox",
        ],
        input=src,
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=True,
        timeout=60,
    ).stdout
    md = re.sub(r"(?m)^(!\[[^\]]*\]\([^)]*\))\\?\n(?=\S)(.+)$", r"\1\n\n*\2*", md)
    md = re.sub(r"(!\[)image(\]\()", r"\1\2", md)
    md = re.sub(r"(?m)\\$", "", md)
    md = re.sub(r"(?m)^</?div[^>]*>\n?", "", md)
    md = re.sub(r"(?s)([^\n])[ \n]*(\$\$.+?\$\$)[ \t]*\n?(?=[^\n])", r"\1\n\n\2\n\n", md)
    md = re.sub(r"(?m)^(\s*[-*+]|\s*\d+[.)])\s{2,}", r"\1 ", md)
    md = re.sub(r"(?m)^(\s*(?:[-*+]|\d+[.)]) .*)\n\n(?=\s*(?:[-*+]|\d+[.)]) )", r"\1\n", md)
    md = re.sub(r"\n{3,}", "\n\n", md)
    b.write_text(md.strip() + "\n", encoding="utf-8")
    return True


if __name__ == "__main__":
    try:
        a = sys.argv[1:]
        if a[:1] == ["read"] and len(a) == 2:
            ok = read(json.loads(a[1]))
        elif a[:1] == ["build"] and len(a) == 2:
            ok = build(a[1])
        elif a[:1] == ["pdf"] and len(a) == 4:
            ok = pdf(*a[1:])
        elif a[:1] == ["convert"] and len(a) == 4:
            ok = convert(*a[1:])
        else:
            sys.exit(__doc__)
        if ok:
            say("done")
    except Exception as e:
        say("error", f"{type(e).__name__}: {e}")
