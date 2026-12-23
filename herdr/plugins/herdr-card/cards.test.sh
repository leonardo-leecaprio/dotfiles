#!/bin/sh
# cards.test.sh: cards.jq on a made-up herdr snapshot; each card is compared as the text it draws
here=$(cd "$(dirname "$0")" && pwd); fail=0
input=$(jq -n '
  def agent($p; $w; $t; $s; $rank; $title): {agent: "claude", pane_id: $p, workspace_id: $w, tab_id: $t, agent_status: $s, terminal_title_stripped: $title, tokens: {rank: $rank}};
  {facts: {
     p1: {branch: "feat/payment-retry", model: "Opus 5.6", effort: "high", plan: "≡ 3/5 재시도 간격을 인자로 바꾸고 테스트 추가"},
     p2: {branch: "main", model: "Opus 5.6", effort: "xhigh", used: 1},
     p3: {branch: "docs/a-branch-name-that-does-not-fit", model: "Sonnet 5.6", effort: "medium", ask: "$ answered long ago"},
     p4: {ask: "$ git push origin fix/rss-date --force-with-lease && echo done now", branch: "fix/rss-date", model: "Opus 5.6", effort: "high", plan: "≡ 1/2 글"},
     gone: {branch: "x"}},
   snapshot: {
     workspaces: [{workspace_id: "w1", label: "쇼핑몰 앱"}, {workspace_id: "w2", label: "블로그"}],
     tabs: [{workspace_id: "w1", tab_id: "t1", label: "1"}, {workspace_id: "w1", tab_id: "t2", label: "티켓 개발 회의록"},
       {workspace_id: "w1", tab_id: "t3", label: "3"}, {workspace_id: "w2", tab_id: "t4", label: "1"}, {workspace_id: "w2", tab_id: "t6", label: "7⠀옛 제목"},
       {workspace_id: "w2", tab_id: "t7", label: "3⠀떠난 세션"}],
     agents: [
       agent("p2"; "w1"; "t2"; "idle"; "3"; "장바구니 속도 개선"),
       (agent("p1"; "w1"; "t1"; "working"; "2"; "결제 재시도 테스트") | .tokens.since = "3m"),
       agent("p3"; "w1"; "t3"; "done"; "2.5"; "문서"),
       agent("p4"; "w2"; "t4"; "blocked"; "0"; "RSS 피드"),
       (agent("p6"; "w2"; "t6"; "idle"; "3"; "사진 정리") | .tokens.flag = "⚑"),
       {agent: "gemini", pane_id: "p5", workspace_id: "w2", tab_id: "t9", agent_status: "idle", tokens: {}}]}}')
# draw <input json> -> the rows of each card in the order config.toml shows them, without the empty ones; "C" is
# the brand icon
draw() {
  printf '%s' "$1" | jq -L "$here" -rf "$here/cards.jq" | while IFS= read -r l; do
    case "$l" in view* | tab* | workspace*) printf '%s\n' "$l" | tr '\t' ' '; continue ;; esac
    # a working card's title, as card.sh spin sends it with its first mark
    case "$l" in spin*) printf 'spin %s %s\n' "$(printf '%s\n' "$l" | cut -f2)" "$(printf '%s\n' "$l" | cut -f3 | jq -r '.params.tokens | .card_title // .card_work' | sed 's/@F@/⠋/')"; continue ;; esac
    printf '%s\n' "$l" | cut -f2
    for k in card_group card_title card_tag card_said card_said2 card_cmd card_cmd2 card_cmd3 card_cmd4 card_where card_icon card_model card_ultra card_todo card_last card_since; do
      printf '%s\n' "$l" | tr '\t' '\n' | sed -n "s/^$k=\(..*\)/  \1/p"
    done
  done | sed "s/$(printf '\356\206\240')/C/"
}
want='view 6 total
p2
  ── at rest 2 ───────────────────
  ○ 장바구니 속도 개…
  쇼핑몰 앱
p1
  │ ⌥ feat/payment-retry
  │ C
  Opus 5.6 · high
  │ ≡ 3/5 재시도 간격을 인자로…
  └ 3m
spin p1 ⠀⠀⠋ 결제 재시도 테스트
p3
  ── 쇼핑몰 앱 2 ─────────────────
  ✓ 문서
p4
  ━━ needs you 1 ━━━━━━━━━━━━━━━━━
  × RSS 피드
  │ $ git push origin
  │   fix/rss-date
  │   --force-with-lease && echo
  │   done now
  └ 블로그
p6
  ⠀⠀○ 사진 정리
  블로그
tab t1 1⠀결제 재시도 테…
tab t3 3⠀문서
tab t4 1⠀RSS 피드
tab t6 2⠀사진 정리
tab t7 3
workspace w1 card_name=쇼핑몰 앱 card_done=✓1
spin w1 ⠋1
workspace w2 card_name=블로그 card_wait=×1'
got=$(draw "$input")
if [ "$got" = "$want" ]; then echo "ok   cards"; else echo "FAIL cards"; printf 'want:\n%s\ngot:\n%s\n' "$want" "$got"; fail=1; fi

# every row fits beside a scrollbar: 31 columns under the title
wide=$(printf '%s' "$input" | jq -L "$here" -rf "$here/cards.jq" | tr '\t' '\n' | grep -E '^card_(where|model|todo|cmd[2-4]?|last|group)=' | sed 's/^[a-z0-9_]*=//' |
  jq -L "$here" -Rr 'include "card-text"; select(cols > (if test("^[━─]") then 32 else 31 end))')
if [ -z "$wide" ]; then echo "ok   no row is too wide"; else echo "FAIL too wide: $wide"; fail=1; fi

# a card that already shows all of this is left alone, so a run without news calls herdr for nothing. Titles over
# 80 characters and a question with a space where the first row ends are what herdr changes
long=$(printf '%s' "$input" | jq '.facts.p4.ask = "$ abcdefghijklmnopqrstuvwxyz next words" | .snapshot.agents[0].terminal_title_stripped = "long title " * 10')
same=$(printf '%s' "$long" | jq -L "$here" -rf "$here/cards.jq" | jq -Rn --argjson in "$long" '
  def stored: .[0:80] | gsub("^ +| +$"; ""); # what herdr keeps of a value
  reduce (inputs | split("\t")) as $l ($in; if $l[0] == "tab" then (.snapshot.tabs[] | select(.tab_id == $l[1]).label) = $l[2] elif $l[0] == "workspace" then reduce $l[2:][] as $t (.; ($t | index("=")) as $i
    | (.snapshot.workspaces[] | select(.workspace_id == $l[1])).tokens[$t[:$i]] = ($t[$i + 1:] | stored))
    elif $l[0] == "pane" then reduce $l[2:][] as $t (.; ($t | index("=")) as $i
    | (.snapshot.agents[] | select(.pane_id == $l[1])) |= if $t[:$i] == "display_agent" then .display_agent = ($t[$i + 1:] | stored) else .tokens[$t[:$i]] = ($t[$i + 1:] | stored) end) else . end)')
got=$(printf '%s' "$same" | jq -L "$here" -rf "$here/cards.jq" | grep -v '^view\|^spin')
if [ -z "$got" ]; then echo "ok   nothing to do the second time"; else echo "FAIL again: $got"; fail=1; fi

# ultracode stands in place of the effort
got=$(printf '%s' "$input" | jq '.facts.p1.ultra = "1"' | jq -L "$here" -rf "$here/cards.jq" | grep '^pane	p1' | tr '\t' '\n' | grep '^card_\(model\|ultra\)' | paste -sd'|' -)
if [ "$got" = 'card_model=Opus 5.6|card_ultra=ultracode' ]; then echo "ok   ultracode"; else echo "FAIL ultracode: $got"; fail=1; fi

# herdr's phone list shows only this name after the tab and the state. It calls an agent that finished while nobody
# was attached idle, so the name says it; a waiting agent's name is what it asks
got=$(printf '%s' "$input" | jq -L "$here" -rf "$here/cards.jq" | tr '\t' '\n' | sed -n 's/^display_agent=//p' | paste -sd'|' -)
want='장바구니 속도 개선|결제 재시도 테스트|✓ 문서|$ git push origin fix/rss-date --force-with-lease && echo done now|사진 정리'
if [ "$got" = "$want" ]; then echo "ok   the names in the phone list"; else echo "FAIL phone list: $got"; fail=1; fi

# an idle agent stays in its workspace, under the working ones, until nobody has used it for two days; Codex goes by its
# time in state
rest() { printf '%s' "$input" | jq "(.facts.p2.used) = $1 | (.snapshot.agents[0].tokens.since) = \"$2\"" | jq -L "$here" -rf "$here/cards.jq" | tr '\t' '\n' | sed -n '/^p2$/,/^pane$/s/^card_pin=//p'; }
got="$(rest 'now - 170000' 9d) $(rest 'now - 173000' 1m) $(rest null 1d3h) $(rest null 2d) $(rest null 12d)"
if [ "$got" = '2.5 3 2.5 3 3' ]; then echo "ok   at rest after two days"; else echo "FAIL two days: $got"; fail=1; fi

# when the agent stops, its open rows are cleared and it folds to one row
got=$(printf '%s' "$same" | jq '(.snapshot.agents[] | select(.pane_id == "p1").agent_status) = "idle" | .snapshot.workspaces[0].tokens.card_work = "⠙1"' | jq -L "$here" -rf "$here/cards.jq" | grep -E '^(pane	p1|workspace)' | tr '\t' '|')
want='pane|p1|card_pin=2.5|card_title=⠀⠀○ 결제 재시도 테스트|card_where=|card_icon=|card_model=|card_todo=|card_last=
workspace|w1|card_work='
if [ "$got" = "$want" ]; then echo "ok   an idle card folds"; else echo "FAIL fold, want: $want"; echo "      got: $got"; fail=1; fi

# a card that folds drops the activity row card.sh sent while it worked
got=$(printf '%s' "$same" | jq '(.snapshot.agents[] | select(.pane_id == "p1")) |= (.agent_status = "done" | .tokens.card_activity = "│ ↳ x · 12m")' | jq -L "$here" -rf "$here/cards.jq" | grep -c '^pane	p1	.*card_activity=$\|^pane	p1	.*card_activity=	')
if [ "$got" = 1 ]; then echo "ok   a folded card drops its activity"; else echo "FAIL folded activity: $got"; fail=1; fi

# a finished agent that was settled by hand goes to the cards at rest, after the idle ones
got=$(printf '%s' "$input" | jq '(.snapshot.agents[] | select(.pane_id == "p3").tokens.flag) = "⚑"' | jq -L "$here" -rf "$here/cards.jq" | grep '^pane	p3' | tr '\t' '|' | cut -d'|' -f4-)
if [ "$got" = 'card_pin=4|card_head=1|card_title=⠀⠀✓ 문서|card_pos=04|card_tag=쇼핑몰 앱' ]; then echo "ok   a settled finished card"; else echo "FAIL settled: $got"; fail=1; fi

# an agent marked unread (●) waits under "finished" too, with a ● of its own
got=$(printf '%s' "$input" | jq '(.snapshot.agents[] | select(.pane_id == "p2").tokens.flag) = "●"' | jq -L "$here" -rf "$here/cards.jq" | grep '^pane	p2' | tr '\t' '|' | cut -d'|' -f4-)
if [ "$got" = 'card_pin=1|card_head=1|card_title=⠀⠀● 장바구니 속도 개선|card_pos=03' ]; then echo "ok   an unread card"; else echo "FAIL unread: $got"; fail=1; fi

# a finished agent that closed its turn with a question shows it, in up to two rows; once it is looked at, no more
got=$(printf '%s' "$input" | jq '.facts.p3.said = "PR을 지금 열까요, 아니면 테스트를 더 돌릴까요?"' | jq -L "$here" -rf "$here/cards.jq" | grep '^pane	p3' | tr '\t' '\n' | sed -n 's/^card_said2\{0,1\}=//p' | paste -sd'|' -)
got="$got/$(printf '%s' "$input" | jq '.facts.p3.said = "x?" | (.snapshot.agents[] | select(.pane_id == "p3").agent_status) = "idle"' | jq -L "$here" -rf "$here/cards.jq" | grep -c 'card_said=.')"
if [ "$got" = '│ PR을 지금 열까요, 아니면|│   테스트를 더 돌릴까요?/0' ]; then echo "ok   a closing question"; else echo "FAIL closing question: $got"; fail=1; fi

# a Codex agent in a pane where a Claude session left a closing question shows none; a short branch such as "ui" keeps
# its row unless the question names it as a word
got=$(printf '%s' "$input" | jq '.facts.p3.said = "x?" | (.snapshot.agents[] | select(.pane_id == "p3").agent) = "codex"' | jq -L "$here" -rf "$here/cards.jq" | grep -c 'card_said=.')
got="$got $(printf '%s' "$input" | jq '.facts.p4.branch = "ui" | .facts.p4.ask = "$ npm run build"' | jq -L "$here" -rf "$here/cards.jq" | grep -c '^pane	p4	.*card_where=│ ⌥ ui')"
got="$got $(printf '%s' "$input" | jq '.facts.p4.branch = "ui" | .facts.p4.ask = "$ git push origin ui"' | jq -L "$here" -rf "$here/cards.jq" | grep -c '^pane	p4	.*card_where=│ ⌥ ui')"
if [ "$got" = '0 1 0' ]; then echo "ok   Codex and short branches"; else echo "FAIL Codex and short branches: $got"; fail=1; fi

# an agent that comes without a tab, between two tabs, still gets its card, and the cards after it still come
got=$(printf '%s' "$input" | jq '.snapshot.agents[0].tab_id = null' | jq -L "$here" -rf "$here/cards.jq" 2>&1 | cut -f1,2 | tr '\t' ' ' | paste -sd'|' -)
want='view 6 total|pane p2|pane p1|spin p1|pane p3|pane p4|pane p6|tab t1|tab t3|tab t4|tab t6|tab t7|workspace w1|spin w1|workspace w2'
if [ "$got" = "$want" ]; then echo "ok   an agent without a tab"; else echo "FAIL no tab: $got"; fail=1; fi

# a question takes up to four rows, the later ones two columns in, and breaks at a space where it can, else after a /
got=$(jq -L "$here" -nr 'include "card-text"; ("? 매뉴얼의 영어 버전도 만들까요?", "? 기존 색인을 지우고 처음부터 다시 만들까요, 아니면 새 색인을 옆에 만들고 끝나면 바꿀까요? 그리고 이 문장은 넘칩니다", "$ make", "Edit ~/dotfiles/herdr/plugins/herdr-card/cards.jq") | rows(4) | join("|")' | paste -sd'/' -)
if [ "$got" = '? 매뉴얼의 영어 버전도|  만들까요?/? 기존 색인을 지우고 처음부터|  다시 만들까요, 아니면 새|  색인을 옆에 만들고 끝나면|  바꿀까요? 그리고 이 문장은…/$ make/Edit ~/dotfiles/herdr/|  plugins/herdr-card/cards.jq' ]; then echo "ok   $got"; else echo "FAIL wrap: $got"; fail=1; fi

# a wide symbol takes two columns, so the tail of the row stays whole
got=$(jq -L "$here" -nr 'include "card-text"; "↳ ✅✅ deploy and check the whole thing" | line(" · 12h05m +12") | "\(cols) \(.)"')
if [ "$got" = '31 │ ↳ ✅✅ deploy a… · 12h05m +12' ]; then echo "ok   wide symbols"; else echo "FAIL wide symbols: $got"; fail=1; fi
exit $fail
