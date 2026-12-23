#!/usr/bin/env python3
"""shot.py <ansi capture> <out.html> <cols>: a tmux capture-pane -e dump as an HTML page drawn on a fixed cell grid,
in the colours and fonts of the Hanji Light look, so headless Chrome can turn it into a PNG."""
import glob
import html
import os
import pwd
import re
import sys
import unicodedata

FG, BG = "#2f2a22", "#f7f2e7"
# Zenbones Light, as Ghostty's theme draws it, with the palette overrides of ghostty/config.ghostty
BASE = ["#f0edec", "#a8334c", "#4f6c31", "#944927", "#286486", "#88507d", "#2b747c", "#2c363c",
        "#6b6152", "#94253e", "#3f5a22", "#803d1c", "#1d5573", "#7b3b70", "#2b747c", "#4f5e68"]


def xterm(n):
    if n < 16:
        return BASE[n]
    if n < 232:
        n -= 16
        v = [0, 95, 135, 175, 215, 255]
        return "#%02x%02x%02x" % (v[n // 36], v[n // 6 % 6], v[n % 6])
    g = 8 + (n - 232) * 10
    return "#%02x%02x%02x" % (g, g, g)


def width(c):
    if unicodedata.combining(c):
        return 0
    return 2 if unicodedata.east_asian_width(c) in "WF" else 1


def parse(text):
    rows = []
    for line in text.split("\n"):
        st = {"fg": None, "bg": None, "b": False, "d": False, "i": False, "u": False, "r": False}
        cells = []
        i = 0
        while i < len(line):
            m = re.match(r"\x1b\[([0-9;:]*)m", line[i:])
            if m:
                ps = [int(p) if p else 0 for p in re.split("[;:]", m.group(1))] or [0]
                k = 0
                while k < len(ps):
                    p = ps[k]
                    if p == 0:
                        st = {"fg": None, "bg": None, "b": False, "d": False, "i": False, "u": False, "r": False}
                    elif p == 1: st["b"] = True
                    elif p == 2: st["d"] = True
                    elif p == 22: st["b"] = st["d"] = False
                    elif p == 3: st["i"] = True
                    elif p == 23: st["i"] = False
                    elif p == 4: st["u"] = True
                    elif p == 24: st["u"] = False
                    elif p == 7: st["r"] = True
                    elif p == 27: st["r"] = False
                    elif 30 <= p <= 37: st["fg"] = BASE[p - 30]
                    elif 90 <= p <= 97: st["fg"] = BASE[p - 82]
                    elif 40 <= p <= 47: st["bg"] = BASE[p - 40]
                    elif 100 <= p <= 107: st["bg"] = BASE[p - 92]
                    elif p == 39: st["fg"] = None
                    elif p == 49: st["bg"] = None
                    elif p in (38, 48):
                        key = "fg" if p == 38 else "bg"
                        if k + 1 < len(ps) and ps[k + 1] == 5:
                            st[key] = xterm(ps[k + 2]); k += 2
                        elif k + 1 < len(ps) and ps[k + 1] == 2:
                            # 38;2;r;g;b, or 38:2::r:g:b with an empty colour space
                            skip = 1 if "::" in m.group(1) else 0
                            r, g, b = ps[k + 2 + skip:k + 5 + skip]
                            st[key] = "#%02x%02x%02x" % (r, g, b); k += 4 + skip
                    k += 1
                i += m.end()
                continue
            if line[i] == "\x1b":  # any other escape: skip it
                m = re.match(r"\x1b\[[0-9;?]*[A-Za-z]|\x1b.", line[i:])
                i += m.end() if m else 1
                continue
            c = line[i]
            w = width(c)
            if w == 0 and cells:
                cells[-1] = (cells[-1][0] + c,) + cells[-1][1:]
            else:
                cells.append((c, w, dict(st)))
            i += 1
        rows.append(cells)
    while rows and not rows[-1]:
        rows.pop()
    return rows


def render(rows, cols):
    out = []
    for cells in rows:
        spans, n = [], 0
        for c, w, st in cells:
            fg, bg = st["fg"] or FG, st["bg"] or BG
            if st["r"]:
                fg, bg = bg, fg
            css = "color:%s;background:%s;width:%dch" % (fg, bg, w)
            if st["b"]: css += ";font-weight:bold"
            if st["d"]: css += ";opacity:.5"
            if st["i"]: css += ";font-style:italic"
            if st["u"]: css += ";text-decoration:underline"
            spans.append('<span style="%s">%s</span>' % (css, html.escape(c)))
            n += w
        if n < cols:
            spans.append('<span style="width:%dch"></span>' % (cols - n))
        out.append("<div>" + "".join(spans) + "</div>")
    return "".join(out)


def main():
    text = open(sys.argv[1], encoding="utf-8", errors="replace").read()
    cols = int(sys.argv[3]) if len(sys.argv) > 3 else 170
    body = render(parse(text), cols)
    fonts = os.path.join(pwd.getpwuid(os.getuid()).pw_dir, "Library/Fonts")

    def face(name, patterns, extra=""):
        for p in patterns:
            found = sorted(glob.glob(os.path.join(fonts, p)))
            if found:
                return '@font-face { font-family: %s; src: url("file://%s"); %s }\n' % (name, found[0], extra)
        return ""
    faces = (face("Icons", ["HerdrAgentIconsMax*.ttf"], "unicode-range: U+E1A0-E1C5;")
             + face("Mimo", ["HerdrAgentMiMo*.ttf"], "unicode-range: U+E1B7;")
             + face("Cell", ["D2Coding-Ver*.ttc", "D2Coding*.ttf", "D2KodingLigatureNerdFontMono-Regular.ttf"])
             + face("Cell", ["D2CodingBold*.ttf", "D2KodingLigatureNerdFontMono-Bold.ttf"], "font-weight: bold;"))
    page = """<!doctype html><meta charset="utf-8"><style>
%shtml, body { margin: 0; background: %s; }
.term { font-family: Icons, Mimo, Cell, D2Coding, "Apple Symbols", "Apple SD Gothic Neo", monospace; font-variant-ligatures: none;
  font-size: 14px; line-height: 19px; padding: 10px 12px; }
.term div { height: 19px; }
.term span { white-space: pre; display: inline-block; overflow: visible; height: 19px; vertical-align: top; }
</style><div class="term">%s</div>""" % (faces, BG, body)
    open(sys.argv[2], "w", encoding="utf-8").write(page)


main()
