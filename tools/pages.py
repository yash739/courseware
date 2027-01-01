"""Read an OCW page's HTML as a flat list of events: headings, links, text and table rows, in order."""

import re
from html.parser import HTMLParser


class Reader(HTMLParser):
    SKIP = {"script", "style", "svg"}

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.ev, self.buf, self.skip, self.href, self.head, self.cell = [], "", 0, None, None, None

    def flush(self):
        t = re.sub(r"\s+", " ", self.buf).strip()
        self.buf = ""
        return t

    def out(self, *e):
        self.ev.append(e)

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        if tag in self.SKIP:
            self.skip += 1
            return
        if re.fullmatch("h[1-6]", tag) or tag in ("a", "td", "th", "tr", "p", "li", "div", "table"):
            t = self.flush()
            if t:
                self.out("text", t)
        if re.fullmatch("h[1-6]", tag):
            self.head = int(tag[1])
        elif tag == "a":
            self.href = a.get("href", "")
        elif tag == "tr":
            self.out(
                "row",
            )
        elif tag in ("td", "th"):
            self.out(
                "cell",
            )

    def handle_endtag(self, tag):
        if tag in self.SKIP:
            self.skip = max(0, self.skip - 1)
            return
        if self.head and re.fullmatch("h[1-6]", tag):
            self.out("head", self.head, self.flush())
            self.head = None
        elif tag == "a" and self.href is not None:
            self.out("link", self.href, self.flush())
            self.href = None
        elif tag in ("td", "th", "p", "li", "div", "tr", "table") and not self.head:
            t = self.flush()
            if t:
                self.out("text", t)

    def handle_data(self, d):
        if not self.skip:
            self.buf += d


def events(s):
    r = Reader()
    r.feed(s or "")
    t = r.flush()
    if t:
        r.out("text", t)
    return r.ev
