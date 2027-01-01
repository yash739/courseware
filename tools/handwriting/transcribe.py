"""Handwritten or scanned pages to LaTeX to PDF, all on this Mac.

    transcribe.py read  <notes.tex> <title> <subtitle> <page images...>     writes the LaTeX, then the PDF beside it
    transcribe.py build <notes.tex>                                         just makes the PDF again after an edit

The reading is done by GLM-OCR (open source, MIT licence), the typesetting by Tectonic. Prints lines the app reads:
"progress 0.4", "status ...", "done", "note ..." and "error ...".
"""
import os, re, subprocess, sys
from pathlib import Path
HERE = Path(__file__).resolve().parent
os.environ.update(HF_HOME=str(HERE / "models"), HF_HUB_OFFLINE="1", TRANSFORMERS_OFFLINE="1", TOKENIZERS_PARALLELISM="false")
say = lambda *a: print(*a, flush=True)

HEAD = r"""\documentclass[11pt]{article}
\usepackage[a4paper, margin=24mm]{geometry}
\usepackage{amsmath, amssymb, array, booktabs, adjustbox}
\usepackage[skip=7pt, indent=0pt]{parskip}
\usepackage{enumitem}
\setlist{nosep, leftmargin=*}
\allowdisplaybreaks
\begin{document}
"""
SPECIAL = {"\\": r"\textbackslash{}", "{": r"\{", "}": r"\}", "%": r"\%", "&": r"\&", "#": r"\#", "_": r"\_", "$": r"\$", "^": r"\^{}", "~": r"\textasciitilde{}", "→": r"$\to$", "⇒": r"$\Rightarrow$", "≤": r"$\le$", "≥": r"$\ge$", "≠": r"$\ne$", "≈": r"$\approx$", "∞": r"$\infty$", "•": r"$\bullet$", "□": r"$\square$", "✓": r"$\checkmark$"}
SPECIAL.update({g: f"$\\{n}$" for g, n in zip("αβγδεζηθικλμνξπρστυφχψωΓΔΘΛΞΠΣΦΨΩ", "alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu nu xi pi rho sigma tau upsilon phi chi psi omega Gamma Delta Theta Lambda Xi Pi Sigma Phi Psi Omega".split())})

def words(s):
    """Plain text with inline maths: the maths is kept, everything else is made safe for LaTeX."""
    out = []
    for i, p in enumerate(re.split(r"(?<!\\)\$((?:(?!\s)(?:\\.|[^$\\])+?(?<!\s)|\s(?:\\.|[^$\\])+?\s))\$(?!\d)", s.replace(r"\(", "$").replace(r"\)", "$"))):
        if i % 2: out.append(f"${p.strip()}$"); continue
        p = p.replace("->", "→").replace("=>", "⇒"); parts = re.split(r"(\*\*.+?\*\*|(?<!\*)\*[^*\s][^*]*\*(?!\*)|`[^`]+`)", p)
        for q in parts:
            safe = lambda x: "".join(SPECIAL.get(c, c) for c in x)
            if q.startswith("**") and q.endswith("**") and len(q) > 4: out.append(r"\textbf{" + safe(q[2:-2]) + "}")
            elif q.startswith("*") and q.endswith("*") and len(q) > 2: out.append(r"\emph{" + safe(q[1:-1]) + "}")
            elif q.startswith("`") and q.endswith("`") and len(q) > 2: out.append(r"\texttt{" + safe(q[1:-1]) + "}")
            else: out.append(safe(q))
    return re.sub(r'(^|[\s(])"', r"\1``", "".join(out)).replace('"', "''")

# Roughly how wide a formula prints, so that only the long ones are shrunk to the page.
wide = lambda b: len(re.sub(r"\\[a-zA-Z]+|[{}^_&\\ ]", lambda m: "x" if len(m[0]) > 1 else "", re.sub(r"\\(left|right|mathbb|mathcal|mathbf|mathrm|text|hat|bar|tilde|displaystyle|sqrt|big|Big)\b", "", re.sub(r"\\d?frac\{([^{}]*)\}\{([^{}]*)\}", lambda m: max(m[1], m[2], key=len), b)))) > 78 and "\\tag" not in b
fit = lambda b: "\\adjustbox{max width=\\linewidth}{$\\displaystyle\n" + b + "\n$}"

def display(blocks):
    """Display formulas; a run of steps that each start with a relation is lined up on it."""
    rel = r"\s*(=|<|>|\\(?:leq?|geq?|approx|sim|equiv|propto|Rightarrow|implies|iff|to|le|ge|neq?)\b)"
    tag = lambda b: re.sub(r"\\tag\*?\{([^}]*)\}", r"\\tag{\1}", b.strip())
    blocks = [tag(b) for b in blocks if b.strip()]
    if len(blocks) > 1 and all(re.match(rel, b) for b in blocks[1:]) and not any("\\\\" in b or "&" in b or "\\begin" in b for b in blocks):
        first = blocks[0]; depth = 0; cut = None
        for m in re.finditer(r"\\left|\\right|[{}()\[\]]|=|\\leq?\b|\\geq?\b|\\approx\b", first):
            t = m[0]
            if t in "{([": depth += 1
            elif t in "})]": depth -= 1
            elif depth == 0 and not t.startswith((r"\left", r"\right")) or (depth == 0 and t in (r"\le", r"\leq")): cut = m.start(); break
        first = first if cut is None else first[:cut] + "&" + first[cut:]
        rows = " \\\\\n".join([first if cut is not None else "&" + first] + ["&" + b for b in blocks[1:]])
        return "\\[\n" + fit("\\begin{aligned}\n" + rows + "\n\\end{aligned}") + "\n\\]" if any(map(wide, blocks)) else "\\begin{align*}\n" + rows + "\n\\end{align*}"
    return "\n".join("\\[\n" + (fit(b) if wide(b) else b) + "\n\\]" for b in blocks)

def table(rows):
    n = max(len(r) for r in rows); line = lambda r: " & ".join(words(c.strip()) for c in r + [""] * (n - len(r))) + r" \\"
    return "\\begin{center}\n\\begin{tabular}{" + "l" * n + "}\n\\toprule\n" + line(rows[0]) + "\n\\midrule\n" + "\n".join(map(line, rows[1:])) + "\n\\bottomrule\n\\end{tabular}\n\\end{center}"

def latex(md):
    """The model writes Markdown with LaTeX maths; turn that into a LaTeX body."""
    md = re.sub(r"(?s)\\\[(.+?)\\\]", r"$$\1$$", md.replace("\r", "")); out = []; i = 0
    def html(m): return "\n\n" + "\n".join("|" + "|".join(re.sub(r"<[^>]+>", "", c).replace("|", "/").replace("\n", " ") for c in re.findall(r"(?is)<t[dh][^>]*>(.*?)</t[dh]>", r)) + "|" for r in re.findall(r"(?is)<tr[^>]*>(.*?)</tr>", m[0])) + "\n\n"
    md = re.sub(r"(?is)<table.*?</table>", html, md)
    chunks = re.split(r"(?s)(\$\$.+?\$\$)", md); run = []
    def flush():
        if run: out.append(display(run)); run.clear()
    for c in chunks:
        if c.startswith("$$") and c.endswith("$$") and len(c) > 4: run.append(c[2:-2]); continue
        if not c.strip(): continue
        flush(); L = c.strip("\n").split("\n"); i = 0
        while i < len(L):
            l = L[i].rstrip(); s = l.strip()
            if not s: out.append(""); i += 1; continue
            if m := re.match(r"(#{1,6})\s+(.*)", s): out.append(("\\section*{", "\\subsection*{", "\\subsubsection*{")[min(len(m[1]), 3) - 1] + words(m[2]) + "}"); i += 1; continue
            if re.fullmatch(r"[-*_]{3,}", s): out.append(r"\medskip\hrule\medskip"); i += 1; continue
            if re.match(r"!\[", s): out.append(r"\emph{[A figure here: see the original page.]}"); i += 1; continue
            if s.startswith("|"):
                rows = []
                while i < len(L) and L[i].strip().startswith("|"):
                    r = L[i].strip().strip("|").split("|"); i += 1
                    if not all(re.fullmatch(r"\s*:?-{2,}:?\s*", x) for x in r): rows.append(r)
                if rows: out.append(table(rows))
                continue
            item = re.compile(r"(\d{1,2})[.)]\s+(.*)|[-*•]\s+(.*)")
            if m := item.match(s):
                kind = "enumerate" if m[1] else "itemize"; out.append("\\begin{" + kind + "}" + (f"[start={m[1]}]" if m[1] and m[1] != "1" else ""))
                while i < len(L) and ((m := item.match(L[i].strip())) and bool(m[1]) == (kind == "enumerate") or (L[i].startswith("  ") and L[i].strip())):
                    out.append(("  \\item " + words(m[2] or m[3] or "")) if m else "  " + words(L[i].strip())); i += 1
                    if i + 1 < len(L) and not L[i].strip() and (n := item.match(L[i + 1].strip())) and bool(n[1]) == (kind == "enumerate"): i += 1
                out.append("\\end{" + kind + "}"); continue
            out.append(words(s)); i += 1
    flush(); return "\n".join(out).strip()

# an equation's number, read as a line of its own, goes back beside the equation
numbered = lambda t: re.sub(r"(?<!\$\})\n\\\]\s*\n\((\d+[a-z]?)\)[ .]*(?=\n|$)", lambda m: f"\\tag{{{m[1]}}}\n\\]", t)

def once(s):
    """Small models sometimes get stuck repeating a line; keep the first few."""
    L, out, k = s.split("\n"), [], 0
    for l in L:
        k = k + 1 if out and l.strip() and l == out[-1] else 0
        if k < 3: out.append(l)
    return "\n".join(out)

MATH = re.compile(r"(?s)\\\[.*?\\\]|\\begin\{(align\*|tabular)\}.*?\\end\{\1\}|(?<!\\)\$[^$]+\$")
typed = lambda m: r"\texttt{" + "".join(SPECIAL.get(c, c) if c in "\\{}%&#_$^~" else c for c in re.sub(r"\s+", " ", m).strip()) + "}"

def typeset(tex, src):
    """One run of Tectonic: (worked, line number of the problem or None, what it said)."""
    work = tex.with_name(".build.tex"); work.write_text(src)
    r = subprocess.run(["tectonic", "--untrusted", "--chatter", "minimal", "--outdir", str(tex.parent), str(work)], capture_output=True, text=True, timeout=120, env=dict(os.environ, PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"))
    if r.returncode == 0: work.with_suffix(".pdf").replace(tex.with_suffix(".pdf")); return True, None, ""
    t = r.stderr + r.stdout; m = re.search(r"\.build\.tex:(\d+): (.+)", t); n = re.search(r"error: !?\s*(.+)", t)
    return False, int(m[1]) if m else None, (m[2] if m else n[1] if n else "The PDF couldn't be made.").strip()[:200]

def build(tex, mend=False):
    """Typeset the notes. When they've just been read, a formula that can't be typeset is shown as typed instead of losing
    the whole PDF; after someone's own edit, the problem is reported and the last good PDF stays."""
    tex = Path(tex); src = tex.read_text(); bad = 0
    try:
        while True:
            ok, line, why = typeset(tex, src)
            if ok: break
            if not mend or bad >= 12: return say("error " + (f"Line {line}: " if line else "") + why)
            # find the first formula without which everything before it works
            F = list(MATH.finditer(src)); lo, hi = 0, len(F)
            def upto(k):
                out, at = [], 0
                for m in F[k:]: out += [src[at:m.start()], "x"]; at = m.end()
                return "".join(out) + src[at:]
            if not F or not typeset(tex, upto(0))[0]: return say("error " + why)
            while hi - lo > 1: mid = (lo + hi) // 2; lo, hi = (mid, hi) if typeset(tex, upto(mid))[0] else (lo, mid)
            m = F[hi - 1]; src = src[:m.start()] + typed(m[0]) + src[m.end():]; bad += 1; tex.write_text(src)
        if bad: say(f"note {bad} formula{'s' if bad > 1 else ''} couldn't be typeset, so {'they are' if bad > 1 else 'it is'} shown as typed. You can correct {'them' if bad > 1 else 'it'} in the LaTeX.")
        return True
    except FileNotFoundError: say("error Tectonic, which makes the PDF, isn't installed.")
    except subprocess.TimeoutExpired: say("error Making the PDF took too long, so it was stopped.")
    finally:
        for f in tex.parent.glob(".build.*"): f.unlink(missing_ok=True)

def read(tex, title, sub, pages):
    say("status Getting ready"); from mlx_vlm import load, generate; from mlx_vlm.prompt_utils import apply_chat_template
    model, proc = load("mlx-community/GLM-OCR-8bit"); ask = apply_chat_template(proc, model.config, "Text Recognition:", num_images=1); body = []
    for i, p in enumerate(pages):
        say(f"status Reading page {i + 1} of {len(pages)}"); say(f"progress {(i + .05) / (len(pages) + .4):.3f}")
        r = generate(model, proc, ask, [p], max_tokens=4096, temperature=0.0, verbose=False); body.append(f"% ---- page {i + 1} ----\n" + (numbered(latex(once(getattr(r, "text", str(r))))) or r"\emph{[Nothing could be read on this page.]}"))
        say(f"progress {(i + 1) / (len(pages) + .4):.3f}")
    Path(tex).write_text(HEAD + "{\\Large\\bfseries " + words(title) + "}" + ("\\\\[2pt]\n{\\small " + words(sub) + "}" if sub else "") + "\n\n\\medskip\n\n" + "\n\n\\bigskip\n\n".join(body) + "\n\n\\end{document}\n")
    say("status Making the PDF"); return build(tex, True)

if __name__ == "__main__":
    try:
        a = sys.argv[1:]
        if a[:1] == ["read"] and len(a) > 4: ok = read(a[1], a[2], a[3], a[4:])
        elif a[:1] == ["build"] and len(a) == 2: ok = build(a[1])
        else: sys.exit(__doc__)
        if ok: say("done")
    except Exception as e: say("error", f"{type(e).__name__}: {e}")
