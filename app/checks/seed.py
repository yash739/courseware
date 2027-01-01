"""Made-up progress, notes and cards for the page pictures: seed.py <folder>"""

import datetime as D, json, os, shutil, sys

T = sys.argv[1].rstrip("/") + "/"
shutil.rmtree(T + "vault", ignore_errors=True)
day = lambda n: (D.date.today() + D.timedelta(n)).isoformat()
cat = {c["id"]: c for c in json.load(open(os.path.expanduser("~/Courseware/catalog.json")))}
L = lambda c: [l for s in cat[c]["sections"] for l in s["lessons"]]
now = (D.datetime.now() - D.datetime(2001, 1, 1)).total_seconds()
P = {}
for l in L("15.401")[:1] + L("15.402")[:9] + L("18.642")[:6] + L("15.070J"):
    P[l["id"]] = {"position": 0, "done": True, "seen": now - 2e5}
P["15.401/part-i-of-present-value-relations"] = {"position": 12, "done": False, "seen": now, "length": 4500}
plan = []
n = 0
for c, dd in (("15.401", (1, 3)), ("18.642", (0, 2, 4))):
    d = -2
    for l in [x for x in L(c) if x["id"] not in P][:22]:
        while (D.date.today() + D.timedelta(d)).weekday() not in dd:
            d += 1
        plan.append({"id": f"p{n}", "lesson": l["id"], "day": day(d)})
        n += 1
        d += 1
plan.append({"id": "now", "lesson": "15.401/part-i-of-present-value-relations", "day": day(0)})
pv = "15.401/part-i-of-present-value-relations"
doc = [l for l in L("15.401") if l["id"] == pv][0]["docs"][0]["id"]
marks = [
    dict(id="b1", lesson=pv, time=3436, label="Why a dollar today is worth more", made=now),
    dict(id="b2", lesson=pv, doc=doc, page=11, label="The annuity formula", made=now - 50),
    dict(id="b3", lesson=L("15.401")[15]["id"], time=1800, label="Diversification, finally", made=now - 90),
    dict(
        id="b4",
        lesson=[l["id"] for l in L("18.642") if l["video"]][9],
        time=1508,
        label="Put-call parity",
        made=now - 99,
    ),
    dict(id="b5", lesson=L("6.041SC")[3]["id"], time=300, label="Geniuses and chocolates", made=now - 120),
]
days = {day(-i): v for i, v in enumerate((2700, 5400, 1800, 6300, 3600, 0, 4500))}
json.dump(
    dict(lessons=P, pages={}, days=days, plan=plan, bookmarks=marks, focus={day(0): 3}, recall={}),
    open(T + "data/progress.json", "w"),
)


def w(p, s):
    os.makedirs(os.path.dirname(T + "vault/" + p), exist_ok=True)
    open(T + "vault/" + p, "w").write(s)


w(
    "Finance Theory I/Part I of Present Value Relations.md",
    f'''---
lesson: "{pv}"
course: "Finance Theory I"
---
## Present value

[57:16](courseware-test://lesson/{pv}?t=3436) A dollar today is worth **more** than a dollar tomorrow:

$$
PV = \\sum_{{t=1}}^{{T}} \\frac{{C_t}}{{(1+r)^t}}
$$

- [x] read the slides
- [ ] redo the annuity example
''',
)
w("Finance Theory I/Options.md", '---\nlesson: "x"\n---\nPut-call parity ties calls, puts and the stock together.\n')
w("My notes/Exam plan.md", "Start with fixed income, then options.\n- [ ] midterm 2008\n")
card = lambda f, b, k, i: f"## {f}\n\n{b}\n\n%% card id={i} kind={k} %%\n\n"
w(
    "Flashcards/Finance Theory I.md",
    '---\ncourse: "15.401"\ncourseware: cards\n---\n'
    + card(
        "CAPM",
        r"$$E[r_i] = r_f + \beta_i\,(E[r_m]-r_f)$$" + "\n\n" + r"where $\beta_i = \sigma_{im}/\sigma_m^2$",
        "formula",
        "a1",
    )
    + card("What does beta measure?", "How much an asset moves **with the market**.", "card", "a2")
    + card("Annuity", r"$$PV = \frac{C}{r}\left(1-\frac{1}{(1+r)^T}\right)$$", "formula", "a3")
    + card("Put-call parity", r"$$C - P = S - Ke^{-rT}$$", "formula", "a4"),
)
w(
    "Flashcards/Topics in Mathematics with Applications in Finance.md",
    '---\ncourse: "18.642"\ncourseware: cards\n---\n'
    + card("Black-Scholes", r"$$C = S\,N(d_1) - Ke^{-rT}N(d_2)$$", "formula", "b1")
    + card("Itô's lemma", r"$$df = f_t\,dt + f_x\,dX + \tfrac12 f_{xx}\,(dX)^2$$", "formula", "b2")
    + card("What is a martingale?", "A process whose best forecast is **its value today**.", "card", "b3"),
)
