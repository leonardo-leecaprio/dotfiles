#!/bin/sh
# board.test.sh: one frame of board.py on a made-up snapshot, and that card.sh board types only into an idle shell
here=$(cd "$(dirname "$0")" && pwd); fail=0; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export HOME="$T"; S="$T/.local/state/herdr-card"; mkdir -p "$S" "$T/bin"
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1"; printf 'want:\n%s\ngot:\n%s\n' "$2" "$3"; fail=1; fi; }
snap=$(jq -n 'def a($p; $pin; $pos; $t): {agent: "claude", pane_id: $p, workspace_id: "w1", agent_status: "idle", terminal_title_stripped: $t, tokens: {card_pin: $pin, card_pos: $pos, since: "3m"}};
  {result: {snapshot: {workspaces: [{workspace_id: "w1", label: "EDR"}], agents: [
    a("p1"; "0"; "01"; "리뷰 화면 고치기"), (a("p2"; "2"; "02"; "a\u001b[31mb") | .tokens.card_ctx_mid = "ctx 55% ▰▰"), a("p3"; "2.5"; "03"; "쉼"), a("p4"; "1"; "04"; "문서")]}}}')
echo '{"ask": "? PR을 지금 열까요?"}' > "$S/ask-p1"
check 'four columns' '
  Idle 1                Working 1             Needs you 1           Done 1
  ────────────────────  ────────────────────  ━━━━━━━━━━━━━━━━━━━━  ────────────────────
  ╭─ 3 ──────────────╮  ╭─ 2 ──────────────╮  ┏━ 1 ━━━━━━━━━━━━━━┓  ╭─ 4 ──────────────╮
  │ ○ 쉼             │  │ ● a [31mb        │  ┃ × 리뷰 화면      ┃  │ ✓ 문서           │
  │ EDR · 3m         │  │ EDR · 3m ctx 55% │  ┃   고치기         ┃  │ EDR · 3m         │
  ╰──────────────────╯  ╰──────────────────╯  ┃ ? PR을 지금      ┃  ╰──────────────────╯
                                              ┃ 열까요?          ┃
                                              ┃ EDR · 3m         ┃
                                              ┗━━━━━━━━━━━━━━━━━━┛

  카드를 누르거나 숫자 키: 그 agent로 이동   휠: 칸 넘기기' "$(printf '%s' "$snap" | python3 "$here/board.py" --once 90 12)"
# every text is readable on what the board itself paints under it, whatever the terminal's own colours
check 'contrast of 4.5 and more' '' "$(printf '%s' "$snap" | PYTHONDONTWRITEBYTECODE=1 python3 -c '
import re, sys; sys.path.insert(0, sys.argv[1]); import board
def lum(c): return sum(k * (x / 12.92 if x <= .04045 else ((x + .055) / 1.055) ** 2.4) for k, x in zip((.2126, .7152, .0722), (int(v) / 255 for v in c)))
snap = board.snapshot(sys.stdin.read()); a = snap["agents"]
a += [{**x, "tokens": {**x["tokens"], k: "ctx 9% ▰"}} for x in a for k, _ in board.CTX]
for line in board.draw(snap, 143, 200, {})[0]:
    for *c, text in re.findall(r"38;2;(\d+);(\d+);(\d+);48;2;(\d+);(\d+);(\d+)m([^\033]*)", line):
        lo, hi = sorted((lum(c[:3]), lum(c[3:])))
        if text.strip() and (hi + .05) / (lo + .05) < 4.5: print(c, text)
' "$here" | sort -u)"
check 'narrow: one column, the rest counted' '  Agents 4  ×1                     ↓2' "$(printf '%s' "$snap" | python3 "$here/board.py" --once 40 14 | sed -n 2p)"
check 'a low window: the top of the card that waits' '┏━ 1 ┃ × 리뷰' "$(printf '%s' "$snap" | python3 "$here/board.py" --once 90 7 | grep -o '┏━ 1\|┃ × 리뷰' | paste -sd' ' -)"
check 'nobody waits: no heavy line' '' "$(printf '%s' "$snap" | sed 's/"card_pin": "0"/"card_pin": "2"/' | python3 "$here/board.py" --once 90 12 | grep '━')"
# a finished agent that closed with a question waits too; its question is at the end of a long text
long=$(printf '긴 설명입니다. %.0s' $(seq 40)); echo "{\"said\": \"$long 배포할까요?\"}" > "$S/said-p4"
got=$(printf '%s' "$snap" | jq '(.result.snapshot.agents[] | select(.pane_id == "p4") | .tokens.card_said) = "│ 긴 설명입니다."' | python3 "$here/board.py" --once 90 40 | grep -oE 'Needs you [0-9]|Done [0-9]|┃ ✓ 문서|배포할까요\?' | paste -sd'|' -)
check 'finished with a question: under Needs you' 'Needs you 2|Done 0|┃ ✓ 문서|배포할까요?' "$got"; rm "$S/said-p4"
check 'no key on the tenth card' '' "$(printf '%s' "$snap" | sed 's/"04"/"10"/' | python3 "$here/board.py" --once 90 12 | grep -o '─ 10 ')"

cat > "$T/bin/herdr" <<'H'
#!/bin/sh
case "$1 $2" in
"workspace list") echo '{"result":{"workspaces":[{"label":"mac","workspace_id":"w0"}]}}' ;;
"tab list") echo "{\"result\":{\"tabs\":[$TABS]}}" ;;
"pane list") echo "{\"result\":{\"panes\":[{\"pane_id\":\"p9\",\"tab_id\":\"t9\",\"agent\":$AGENT}]}}" ;;
"pane process-info") echo "{\"result\":{\"process_info\":{\"shell_pid\":7,\"foreground_process_group_id\":$FG}}}" ;;
"tab create") echo create >> "$HOME/log"; echo '{"result":{"root_pane":{"pane_id":"new"}}}' ;;
*) echo "$1 $2 $3" >> "$HOME/log" ;;
esac
H
chmod +x "$T/bin/herdr"; export PATH="$T/bin:$PATH" TABS='' AGENT=null FG=7
board() { : > "$T/log"; sh "$here/card.sh" board "$@"; paste -sd'|' - < "$T/log"; }
check 'opens a tab' 'create|pane run new' "$(board)"
check 'no tab at a restart: none is made' '' "$(board again)"
TABS='{"label":"board","tab_id":"t9"}'
check 'starts again in the shell of its tab' 'pane run p9' "$(board again)"
FG=8; check 'leaves a running board alone' '' "$(board)"
FG=7 AGENT='"claude"'; check 'never types into an agent' '' "$(board)"
exit $fail
