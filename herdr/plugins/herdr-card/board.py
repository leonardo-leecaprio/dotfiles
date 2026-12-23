#!/usr/bin/env python3
"""The agent board: every agent as a card under Idle, Working, Needs you or Done, in the workspace "mac".

card.sh board opens it. It only reads herdr's snapshot and the $card_* tokens that cards.jq and card.sh set; a click on
a card, or its number, goes to that agent. The columns follow herdr.dev/layouts/Jameson13B/herdr-agent-board.
  board.py                    draw until Ctrl+C
  board.py --once <w> <h>     one frame without colours, from a snapshot on stdin (board.test.sh)
"""
import json, os, re, select, shutil, subprocess, sys, termios, time, tty, unicodedata

STATE = os.path.expanduser("~/.local/state/herdr-card")
# name, the card_pin values of cards.jq, mark, colour, the card's tint
COLUMNS = [("Idle", ("2.5", "3", "4"), "○", "#5d5445", "#ebe3d3"), ("Working", ("2",), "●", "#7f4410", "#f6e0b0"),
           ("Needs you", ("0",), "×", "#a8233f", "#f8d3d3"), ("Done", ("1",), "✓", "#3f5c20", "#d9e6c3")]
# the board paints its own paper: the terminal it is seen in, over ssh too, may be a dark one
PAPER, INK, GREY = "#f7f2e7", "#2f2a22", "#574f42"
CTX = [("card_ctx_crit", "#8c3a12"), ("card_ctx_hi", "#a33f00"), ("card_ctx_mid", "#1f5877"), ("card_ctx_n", GREY)]
HINT = "카드를 누르거나 숫자 키: 그 agent로 이동   휠: 칸 넘기기"
TOP, SIDE, GAP = 1, 2, 2  # blank rows above, blank columns at the sides and between the columns
NARROW = 86  # below this four columns do not fit, and the cards go in one

def char_width(c):
    return 0 if unicodedata.combining(c) else 2 if unicodedata.east_asian_width(c) in "WF" else 1

def width(s):
    return sum(map(char_width, s))

def clean(s):
    """Titles and questions come from the agents: no control character of theirs may reach the terminal."""
    return " ".join("".join(c if c.isprintable() else " " for c in unicodedata.normalize("NFC", s or "")).split())

def fit(s, n):
    if width(s) > n:
        while s and width(s) > n - 1:
            s = s[:-1]
        s += "…"
    return s + " " * (n - width(s))

def wrap(s, n, rows):
    out = []
    while s and len(out) < rows - 1 and width(s) > n:
        cut = used = 0
        while used + char_width(s[cut]) <= n:
            used += char_width(s[cut])
            cut += 1
        space = s.rfind(" ", 1, cut + 1)
        cut = space if space > 0 else cut
        out.append(s[:cut])
        s = s[cut:].lstrip()
    return out + [fit(s, n)] if s else out

def paint(s, colour, ground=PAPER, bold=False):
    r, g, b, x, y, z = (int(c[i:i + 2], 16) for c in (colour, ground) for i in (1, 3, 5))
    return f"\033[{'1;' if bold else ''}38;2;{r};{g};{b};48;2;{x};{y};{z}m{s}\033[0m"

def noted(kind, pane):
    """The question in full, which card.sh keeps in a file; the tokens hold it cut to the sidebar's rows."""
    try:
        with open(f"{STATE}/{kind}-{pane}") as f:
            return json.load(f).get(kind) or ""
    except (OSError, ValueError, AttributeError):
        return ""

def card(agent, space, n):
    """A card as lines n columns wide."""
    t = agent.get("tokens") or {}
    _, _, mark, colour, tint = next(c for c in COLUMNS if pin(agent) in c[1])
    if t.get("card_said"):
        mark = "✓"  # as in the sidebar, which has it under finished
    # the heavy line is for the agents that wait, as in the sidebar
    side, flat, tl, tr, bl, br = "┃━┏┓┗┛" if pin(agent) == "0" else "│─╭╮╰╯"
    inner = n - 4
    row = lambda *parts: paint(side, colour) + "".join(paint(text, c, tint, bold) for text, c, bold in ((" ", INK, False), *parts, (" ", INK, False))) + paint(side, colour)
    key = t.get("card_pos", "").lstrip("0")
    title = wrap(clean(agent.get("terminal_title_stripped") or agent["agent"]), inner - 2, 3)
    top = f"{flat} {key} " if len(key) == 1 else ""  # only 1 to 9 are keys
    lines = [paint(tl + top + flat * (n - 2 - len(top)) + tr, colour)]
    for i, text in enumerate(title):
        lines.append(row((" " if i else mark, colour, True), (" " + fit(text, inner - 2), INK, pin(agent) not in COLUMNS[0][1])))
    kind = ("said" if t.get("card_said") else "ask") if pin(agent) == "0" else None
    said = clean(noted(kind, agent["pane_id"]) or t.get("card_cmd" if kind == "ask" else "card_said", "").lstrip("│ ")) if kind else ""
    asked = wrap(said, inner, 99)
    if len(asked) > 10:  # the question is at the end
        asked = [fit("…", inner)] + asked[-9:]
    lines += [row((fit(r, inner), colour, False)) for r in asked]
    if pin(agent) == "2" and t.get("card_activity"):
        lines.append(row((fit(clean(t["card_activity"].lstrip("│ ")), inner), GREY, False)))
    ctx, ctx_colour = next(((" " + " ".join(t[k].split()[:2]), c) for k, c in CTX if t.get(k)), ("", GREY))
    where = clean(" · ".join(filter(None, [space, t.get("since")])))
    if width(where) + width(ctx) > inner:
        ctx = ctx.replace("ctx ", "")
    return lines + [row((fit(where, inner - width(ctx)), GREY, False), (ctx, ctx_colour, ctx_colour != GREY)), paint(bl + flat * (n - 2) + br, colour)]

def pin(agent):
    t = agent.get("tokens") or {}
    # a finished agent whose turn closed with a question, by cards.jq: it waits for an answer too
    p = "0" if t.get("card_pin") == "1" and t.get("card_said") else t.get("card_pin")
    # an agent without a card (neither Claude nor Codex), or one so new that cards.jq has not run
    return p if any(p in c[1] for c in COLUMNS) else {"blocked": "0", "working": "2", "done": "1"}.get(agent.get("agent_status"), "2.5")

def draw(snap, w, h, scroll, hint=HINT):
    """-> the lines of a frame, and what a click finds: (column's x range, [(y range, pane id)]) per column."""
    spaces = {s["workspace_id"]: s.get("label", "") for s in snap["workspaces"]}
    agents = sorted(snap["agents"], key=lambda a: (a.get("tokens") or {}).get("card_pos", "99"))
    columns = [(name, pins, colour, tint) for name, pins, _, colour, tint in COLUMNS]
    if w < NARROW:
        columns = [("Agents", tuple(p for c in COLUMNS for p in c[1]), INK, PAPER)]
    n = (w - 2 * SIDE - GAP * (len(columns) - 1)) // len(columns)
    room = h - TOP - 2  # the last two rows: a blank one and the hint
    drawn, hits = [], []
    for i, (name, pins, colour, tint) in enumerate(columns):
        cards = [a for a in agents if pin(a) in pins]
        scroll[i] = max(0, min(scroll.get(i, 0), len(cards) - 1))
        lines, found = [], []
        for a in cards[scroll[i]:]:
            c = card(a, spaces.get(a["workspace_id"], ""), n)
            left_over = room - 2 - len(lines)
            if len(c) > left_over and (found or left_over < 2):
                break
            c = c[:left_over]  # a window too low for even one card shows its top
            found.append((TOP + 2 + len(lines), TOP + 2 + len(lines) + len(c), a["pane_id"]))
            lines += c
        below = len(cards) - scroll[i] - len(found)
        more = (f"↑{scroll[i]} " if scroll[i] else "") + (f"↓{below} " if below else "")
        # the heavy line only when somebody waits, the colours always; one column says so in its heading, wherever it is scrolled
        waiting = sum(pin(a) == "0" for a in cards)
        label, alarm = f"{name} {len(cards)}", f"  ×{waiting}" if waiting and w < NARROW else ""
        head = [paint(label, colour, PAPER, True) + paint(alarm, COLUMNS[2][3], PAPER, True) + paint(fit("", n - len(label + alarm + more)) + more, colour, PAPER, True),
                paint(("━" if waiting and w >= NARROW else "─") * n, colour)]
        if not cards:
            lines = [paint(fit("없음", n), GREY)]
        drawn.append((head + lines + [paint(" " * n, INK)] * room)[:room])
        left = SIDE + i * (n + GAP)
        hits.append((left, left + n, found))
    blank = paint(" " * w, INK)
    side, gap = paint(" " * SIDE, INK), paint(" " * GAP, INK)
    rest = paint(" " * (w - SIDE - len(columns) * n - GAP * (len(columns) - 1)), INK)
    body = [side + gap.join(c[y] for c in drawn) + rest for y in range(room)]
    return [blank] * TOP + body + [blank, side + paint(fit(hint, w - SIDE), GREY if hint == HINT else COLUMNS[2][3])], hits

def snapshot(text):
    return json.loads(text)["result"]["snapshot"]

def run():
    fd = sys.stdin.fileno()
    saved = termios.tcgetattr(fd)
    snap, last, read_at, good_at, hits, scroll = None, None, 0, time.monotonic(), [], {}
    try:
        tty.setcbreak(fd)
        sys.stdout.write("\033[?1049h\033[?25l\033[?1000h\033[?1006h")  # own screen, no cursor, clicks and wheel
        while True:
            if time.monotonic() - read_at >= 2:
                read_at = time.monotonic()
                try:
                    snap = snapshot(subprocess.run(["herdr", "api", "snapshot"], capture_output=True, timeout=5).stdout)
                    good_at = time.monotonic()
                except (OSError, ValueError, KeyError, subprocess.TimeoutExpired):
                    pass  # herdr is busy; the next read is 2 s away
            silent = int(time.monotonic() - good_at)
            if snap or silent >= 10:
                w, h = shutil.get_terminal_size()
                hint = HINT if silent < 10 else f"herdr가 {silent}초째 응답하지 않습니다. 화면은 그 전의 것입니다."
                frame, hits = draw(snap or {"workspaces": [], "agents": []}, w, h, scroll, hint)
                if frame != last:
                    last = frame
                    sys.stdout.write("\033[?2026h\033[H" + "\r\n".join(frame) + "\033[J\033[?2026l")
                    sys.stdout.flush()
            if not select.select([fd], [], [], 0.5)[0]:
                continue
            keys = os.read(fd, 4096).decode(errors="ignore")
            target = None
            for button, x, y, end in re.findall(r"\033\[<(\d+);(\d+);(\d+)([Mm])", keys):
                x, y = int(x) - 1, int(y) - 1
                for i, (left, right, found) in enumerate(hits):
                    if left <= x < right:
                        if button in ("64", "65"):
                            scroll[i] = scroll.get(i, 0) + (1 if button == "65" else -1)
                        elif button == "0" and end == "m":  # on release, or the agent would get the rest of the click
                            target = next((p for top, bottom, p in found if top <= y < bottom), None)
            digit = re.fullmatch(r"[1-9]", keys)
            if digit and snap:
                target = next((a["pane_id"] for a in snap["agents"] if (a.get("tokens") or {}).get("card_pos") == "0" + digit[0]), None)
            if target:
                try:
                    subprocess.run(["herdr", "agent", "focus", target], capture_output=True, timeout=5)
                except (OSError, subprocess.TimeoutExpired):
                    pass  # another click tries again
    except KeyboardInterrupt:
        pass
    finally:
        sys.stdout.write("\033[?1006l\033[?1000l\033[?25h\033[?1049l")
        sys.stdout.flush()
        termios.tcsetattr(fd, termios.TCSADRAIN, saved)

if __name__ == "__main__":
    if sys.argv[1:2] == ["--once"]:
        frame, _ = draw(snapshot(sys.stdin.read()), int(sys.argv[2]), int(sys.argv[3]), {})
        print("\n".join(re.sub(r"\033\[[0-9;]*m", "", l).rstrip() for l in frame))
    else:
        run()
