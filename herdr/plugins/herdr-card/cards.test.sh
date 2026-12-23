#!/bin/sh
# cards.test.sh: cards.jq on a made-up herdr snapshot; each card is compared as the text it draws
here=$(cd "$(dirname "$0")" && pwd); fail=0
input=$(jq -n '
  def agent($p; $w; $t; $s; $rank; $title): {agent: "claude", pane_id: $p, workspace_id: $w, tab_id: $t, agent_status: $s, terminal_title_stripped: $title, tokens: {rank: $rank}};
  {quota: "quota 7d 51% ↻4d10h",
   facts: {
     p1: {branch: "feat/payment-retry", model: "Opus 5.6", effort: "high", plan: "≡ 3/5 재시도 간격을 인자로 바꾸고 테스트 추가"},
     p2: {branch: "main", model: "Opus 5.6", effort: "xhigh"},
     p3: {branch: "docs/a-branch-name-that-does-not-fit", model: "Sonnet 5.6", effort: "medium", ask: "$ answered long ago"},
     p4: {ask: "$ git push --force origin fix/rss-date"},
     gone: {branch: "x"}},
   snapshot: {
     workspaces: [{workspace_id: "w1", label: "쇼핑몰 앱"}, {workspace_id: "w2", label: "블로그"}],
     tabs: [{workspace_id: "w1", tab_id: "t1", label: "1"}, {workspace_id: "w1", tab_id: "t2", label: "티켓 개발 회의록"},
       {workspace_id: "w1", tab_id: "t3", label: "3"}, {workspace_id: "w2", tab_id: "t4", label: "1"}, {workspace_id: "w2", tab_id: "t6", label: "7⠀옛 제목"}],
     agents: [
       agent("p2"; "w1"; "t2"; "idle"; "3"; "장바구니 속도 개선"),
       agent("p1"; "w1"; "t1"; "working"; "2"; "결제 재시도 테스트"),
       agent("p3"; "w1"; "t3"; "done"; "2.5"; "문서"),
       agent("p4"; "w2"; "t4"; "blocked"; "0"; "RSS 피드"),
       agent("p6"; "w2"; "t6"; "idle"; "3"; "사진 정리"),
       {agent: "gemini", pane_id: "p5", workspace_id: "w2", tab_id: "t9", agent_status: "idle", tokens: {}}]}}')
# draw <input json> -> the rows of each card in the order config.toml shows them, without the empty ones; "C" is
# the brand icon
draw() {
  printf '%s' "$1" | jq -L "$here" -rf "$here/cards.jq" | while IFS= read -r l; do
    case "$l" in tab*) printf '%s\n' "$l" | tr '\t' ' '; continue ;; esac
    printf '%s\n' "$l" | cut -f2
    for k in card_group card_title card_where card_model card_todo card_cmd card_quota card_last; do
      printf '%s\n' "$l" | tr '\t' '\n' | sed -n "s/^$k=\(..*\)/  \1/p"
    done
  done | sed "s/$(printf '\356\206\240')/C/"
}
want='p2
  ⠀⠀○ 장바구니 속도 개선
  └ 티켓 개발…
p1
  ━━ 쇼핑몰 앱 ━━━━━━━━━━━━━━━━━━━
  ◐ 결제 재시도 테스트
  │ ⎇ feat/payment-retry
  │ C  Opus 5.6 · high
  │ ≡ 3/5 재시도 간격을 인자로…
  └ tab 1
p3
  ⠀⠀✓ 문서
  │ ⎇ docs/a-branch-name-that-do…
  │ C  Sonnet 5.6 · medium
  └ tab 3
p4
  ━━ needs you ━━━━━━━━━━━━━━━━━━━
  × RSS 피드
  │ $ git push --force origin fi…
  │ quota 7d 51% ↻4d10h
  └ 블로그
p6
  ━━ 블로그 ━━━━━━━━━━━━━━━━━━━━━━
  ○ 사진 정리
  └ tab 2
tab t1 1⠀결제 재시도 테…
tab t3 3⠀문서
tab t4 1⠀RSS 피드
tab t6 2⠀사진 정리'
got=$(draw "$input")
if [ "$got" = "$want" ]; then echo "ok   cards"; else echo "FAIL cards"; printf 'want:\n%s\ngot:\n%s\n' "$want" "$got"; fail=1; fi

# every row fits beside a scrollbar: 31 columns under the title
wide=$(printf '%s' "$input" | jq -L "$here" -rf "$here/cards.jq" | tr '\t' '\n' | grep -E '^card_(where|model|todo|cmd|quota|last|group)=' | sed 's/^[a-z_]*=//' |
  jq -L "$here" -Rr 'include "text"; select(cols > (if startswith("━") then 32 else 31 end))')
if [ -z "$wide" ]; then echo "ok   no row is too wide"; else echo "FAIL too wide: $wide"; fail=1; fi

# a card that already shows all of this is left alone, so a run without news calls herdr for nothing
same=$(printf '%s' "$input" | jq -L "$here" -rf "$here/cards.jq" | jq -Rn --argjson in "$input" '
  reduce (inputs | split("\t")) as $l ($in; if $l[0] == "tab" then (.snapshot.tabs[] | select(.tab_id == $l[1]).label) = $l[2] else reduce $l[2:][] as $t (.; ($t | index("=")) as $i
    | (.snapshot.agents[] | select(.pane_id == $l[1])) |= if $t[:$i] == "display_agent" then .display_agent = $t[$i + 1:] else .tokens[$t[:$i]] = $t[$i + 1:] end) end)')
got=$(printf '%s' "$same" | jq -L "$here" -rf "$here/cards.jq")
if [ -z "$got" ]; then echo "ok   nothing to do the second time"; else echo "FAIL again: $got"; fail=1; fi

# herdr's phone list calls an agent that finished while nobody was attached idle, so its name says it
got=$(printf '%s' "$input" | jq -L "$here" -rf "$here/cards.jq" | tr '\t' '\n' | grep '^display_agent=✓')
if [ "$got" = 'display_agent=✓ 문서' ]; then echo "ok   a finished agent is marked in the phone list"; else echo "FAIL phone list: $got"; fail=1; fi

# when the agent stops, its open rows are cleared
got=$(printf '%s' "$same" | jq '(.snapshot.agents[] | select(.pane_id == "p1").agent_status) = "idle"' | jq -L "$here" -rf "$here/cards.jq" | tr '\t' '|')
want='pane|p1|card_title=○ 결제 재시도 테스트|card_where=|card_model=|card_todo='
if [ "$got" = "$want" ]; then echo "ok   an idle card folds"; else echo "FAIL fold, want: $want"; echo "      got: $got"; fail=1; fi
exit $fail
