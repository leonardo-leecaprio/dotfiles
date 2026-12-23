#!/bin/sh
# test.sh: card.sh against stubbed iostat, vm_stat, sysctl, df, ps and herdr: the usage row at each colour
# threshold, the low-disk alert, and which worktrees count as in use
here=$(cd "$(dirname "$0")" && pwd)
export T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
# in a herdr pane this names the live server, and card.sh would write to it
export HOME="$T" PATH="$T:$PATH" HERDR_SOCKET_PATH="$T/no.sock"
stub() { printf '#!/bin/sh\n%s\n' "$2" > "$T/$1"; chmod +x "$T/$1"; }
stub iostat 'printf "      cpu    load average\n us sy id   1m   5m   15m\n  0  0100  1.00 1.00 1.00\n%s  1.00 1.00 1.00\n" "$CPU"'
# 1000 pages of 16384 bytes: 400 - 50 + 200 + 170 used = 72%
stub vm_stat 'echo "Mach Virtual Memory Statistics: (page size of 16384 bytes)
Pages wired down:                200.
Pages purgeable:                  50.
Anonymous pages:                 400.
Pages stored in compressor:      999.
Pages occupied by compressor:    170."'
stub sysctl 'case "$2" in hw.memsize) echo 16384000 ;; *) echo "$PRESSURE" ;; esac'
stub df 'printf "Filesystem 1G-blocks Used Available Capacity\n/dev/disk3s5 460 279 %s 64%%\n" "$DISK"'
# an alert sent past herdr, to the tty of a herdr client, ends up in this file
stub ps 'echo "..$T/tty herdr"'
wt() { printf '{"is_linked_worktree":true,"path":"/r/%s","branch":"feat/%s"}' "$1" "$1"; }
WTS="$(wt a),$(wt b),$(wt c)"; export WTS
stub herdr 'case "$1 $2" in
"workspace list") echo "{\"result\":{\"workspaces\":[{\"workspace_id\":\"w1\"},{\"workspace_id\":\"w2\"$W2}]}}" ;;
"pane list") echo "{\"result\":{\"panes\":[{\"pane_id\":\"p1\",\"workspace_id\":\"w1\",\"agent\":\"claude\",\"cwd\":\"/r\"},{\"pane_id\":\"p2\",\"workspace_id\":\"w1\",\"cwd\":\"/r\"}]}}" ;;
"worktree list") echo "{\"result\":{\"source\":{\"repo_root\":\"/r\"},\"worktrees\":[$WTS]}}" ;;
"pane get") echo "{\"result\":{\"pane\":{\"agent_status\":\"${ST:-working}\"}}}" ;;
"api snapshot") echo "{\"result\":{\"snapshot\":{\"workspaces\":[{\"workspace_id\":\"w1\",\"label\":\"EDR\"}],\"tabs\":[{\"tab_id\":\"t1\",\"label\":\"1\"}],\"agents\":[{\"agent\":\"claude\",\"pane_id\":\"p1\",\"workspace_id\":\"w1\",\"tab_id\":\"t1\",\"agent_status\":\"${ST:-working}\",\"terminal_title_stripped\":\"a * b\",\"tokens\":{}}]}}}" ;;
*) echo "$*" >> "$T/log" ;;
esac'
fail=0
# running: the statusline's background part is still at work
running() { [ -e "$T/.local/state/herdr-card/busy-p1" ]; }
# check <iostat's us sy id> <pressure level> <free GB> <the line the tab bar shows>
check() {
  : > "$T/log"
  CPU=$1 PRESSURE=$2 DISK=$3 sh "$here/card.sh" usage
  got=$(cat "$T/.local/state/herdr-card/stats")
  if [ "$got" = "$4" ]; then echo "ok   $got"; else echo "FAIL want: $4"; echo "      got: $got"; fail=1; fi
}
check '  0  0100' 1 157 'cpu 0% · mem 72% · 157G free'
check ' 80  9 11' 1 60 'cpu 89% · mem 72% · 60G free'
check ' 80 10 10' 2 59 'cpu 90%! · mem 72%! · 59G free!'
check ' 76 24  0' 4 40 'cpu 100%! · mem 72%!! · 40G free!'
check '  4  4 92' 1 39 'cpu 8% · mem 72% · 39G free!!'
# no workspace carries it any more
grep -q 'card_cpu\|card_rule' "$T/log" && { echo "FAIL usage still on a workspace: $(grep card_cpu "$T/log")"; fail=1; }

# the turning mark starts again though the pid it left belongs to another process by now, as after a restart
echo $$ > "$T/.local/state/herdr-card/spin.pid"; CPU='  4  4 92' PRESSURE=1 DISK=99 sh "$here/card.sh" usage; /bin/sleep .3
if [ "$(cat "$T/.local/state/herdr-card/spin.pid")" != $$ ]; then echo "ok   spin starts past a stale pid"; else echo "FAIL spin not started past a stale pid"; fail=1; fi

# one alert on the way down, none while it hovers, armed again at 60 (the checks above end at 39: start afresh)
rm -f "$T/.local/state/herdr-card/disk-low"; got=""
for d in 40 39 38 45 39 60 59 37; do
  : > "$T/log"; CPU='  4  4 92' PRESSURE=1 DISK=$d sh "$here/card.sh" usage
  got="$got$(grep '^notification' "$T/log");"
done
want=';notification show Disk low --body 39G free;;;;;;notification show Disk low --body 37G free;'
if [ "$got" = "$want" ]; then echo "ok   $got"; else echo "FAIL want: $want"; echo "      got: $got"; fail=1; fi

# in use: the session moved to /r/a, its running subagent works in /r/b/src. Claude has left pane p2,
# so the directory it last reported there, /r/c, no longer counts.
: > "$T/log"; rm -f "$T/.local/state/herdr-card/worktrees.stamp"; mkdir -p "$T/s/subagents"
printf '/r/c\n' > "$T/.local/state/herdr-card/wt-p2"
echo '{"text":"Async agent launched successfully. (internal) agentId: ab12"}' > "$T/s.jsonl"
echo '{"description":"x"}' > "$T/s/subagents/agent-ab12.meta.json"
echo '{"cwd":"/r/b/src","message":"\"cwd\":\"/r/c\""}' > "$T/s/subagents/agent-ab12.jsonl"
echo "{\"transcript_path\":\"$T/s.jsonl\",\"workspace\":{\"current_dir\":\"/r/a\"}}" | HERDR_PANE_ID=p1 sh "$here/card.sh" claude-statusline
i=0; until grep -q ' w1 .*card_wt_1=' "$T/log" && ! running || [ $i -ge 50 ]; do sleep .1; i=$((i + 1)); done
got=$(grep ' w1 .*card_wt_1=' "$T/log" | sed 's/ --token /\n/g' | grep '^card_wt_.*=.' | paste -sd' ' -)
want='card_wt_1=● feat/a card_wt_2=● feat/b card_wt_more=○ feat/c'
if [ "$got" = "$want" ]; then echo "ok   $got"; else echo "FAIL want: $want"; echo "      got: $got"; fail=1; fi

# herdr alone says when an agent has stopped: it reads the whole screen, and a finished subagent, shell or
# todo list only means that Claude goes on with the result. None of these may alert.
settle() { i=0; until grep -q "$1" "$T/log" && ! running || [ $i -ge 120 ]; do sleep .1; i=$((i + 1)); done; }
plan='{"type":"assistant","message":{"content":[{"type":"tool_use","name":"mcp__ccd_turn__update_plan","input":{"items":[{"content":"a","status":"%s"}]}}]}}\n'
status() { : > "$T/log"; echo "{\"transcript_path\":\"$T/s.jsonl\",\"workspace\":{\"current_dir\":\"/r/a\"}}" | HERDR_PANE_ID=p1 sh "$here/card.sh" claude-statusline; settle 'card_last='; cat "$T/log" >> "$T/all"; }
: > "$T/all"; : > "$T/tty"
# shellcheck disable=SC2059
printf "$plan" in_progress >> "$T/s.jsonl"; status
got=$(sed 's/ --token /\n/g' "$T/all" | grep -E '^card_(activity|todo|title)=.' | paste -sd';' -)
got="$got;$(jq -r .params.tokens.card_title "$T/.local/state/herdr-card/spin")"
want='card_activity=│ ↳ x · 0m;card_todo=│ ≡ 1/1 a;@F@ a * b'
if [ "$got" = "$want" ]; then echo "ok   $got"; else echo "FAIL want: $want"; echo "      got: $got"; fail=1; fi
echo '{"text":"<task-id>ab12</task-id> <summary>Agent x completed</summary>"}' >> "$T/s.jsonl"
# shellcheck disable=SC2059
printf "$plan" completed >> "$T/s.jsonl"; status
echo "{\"hook_event_name\":\"Stop\",\"transcript_path\":\"$T/s.jsonl\"}" | HERDR_PANE_ID=p1 sh "$here/card.sh" activity
got="$(grep '^notification' "$T/all" "$T/log")$(tr -d '\033\007' < "$T/tty")"
if [ -z "$got" ]; then echo "ok   no alert for a finished subagent, todo list or turn"; else echo "FAIL alerts: $got"; fail=1; fi

# the quota of each window the account reports, "!" from 90%, at the end of the usage line
quota() {
  : > "$T/log"; echo "{\"transcript_path\":\"$T/s.jsonl\",\"rate_limits\":$1}" | HERDR_PANE_ID=p1 sh "$here/card.sh" claude-statusline; settle 'card_last='
  CPU='  4  4 92' PRESSURE=1 DISK=99 sh "$here/card.sh" usage; got=$(sed -n 's/^cpu 8% · mem 72% · 99G free · //p' "$T/.local/state/herdr-card/stats")
  if [ "$got" = "$2" ]; then echo "ok   $got"; else echo "FAIL want: $2"; echo "      got: $got"; fail=1; fi
}
in2h=$(( $(date +%s) + 7915 )); in4d=$(( $(date +%s) + 386400 ))
quota "{\"seven_day\":{\"used_percentage\":38,\"resets_at\":$in4d}}" 'quota 7d 38% ↻4d11h'
quota "{\"five_hour\":{\"used_percentage\":42.6,\"resets_at\":$in2h},\"seven_day\":{\"used_percentage\":93,\"resets_at\":$in4d}}" '5h 42% ↻2h11m · !7d 93% ↻4d'
# every session reports the numbers of its own last reply, so an idle one is behind, and a new one has none yet
quota "{\"seven_day\":{\"used_percentage\":38,\"resets_at\":$in4d}}" '5h 42% ↻2h11m · !7d 93% ↻4d'
quota '{}' '5h 42% ↻2h11m · !7d 93% ↻4d'
# with no Claude session left to report, the number would stand still
touch -t "$(date -v-6M +%Y%m%d%H%M.%S)" "$T/.local/state/herdr-card/quota"; : > "$T/log"; CPU='  4  4 92' PRESSURE=1 DISK=99 sh "$here/card.sh" usage
if grep -q 'card_quota=.*quota\|card_quota=5h' "$T/log"; then echo "FAIL old quota shown"; fail=1; else echo "ok   an old quota goes"; fi
# a new window starts low
quota "{\"five_hour\":{\"used_percentage\":3,\"resets_at\":$((in2h + 10015))}}" '5h 3% ↻4h58m · !7d 93% ↻4d'

# a tool that has run for a minute: its description, else its command without the leading cd
act() {
  : > "$T/log"; echo "{\"tool_use_id\":\"u1\",\"tool_name\":\"Bash\",\"tool_input\":$1}" | HERDR_PANE_ID=p1 sh "$here/card.sh" tool
  touch -t "$(date -v-6M +%Y%m%d%H%M.%S)" "$T/.local/state/herdr-card/run-p1"
  echo "{\"transcript_path\":\"$T/s.jsonl\"}" | HERDR_PANE_ID=p1 sh "$here/card.sh" claude-statusline; settle 'card_last='
  got=$(sed 's/ --token /\n/g' "$T/log" | sed -n 's/^card_activity=//p')
  if [ "$got" = "$2" ]; then echo "ok   $got"; else echo "FAIL want: $2"; echo "      got: $got"; fail=1; fi
}
act '{"command":"cd /a/b && npm test","description":"전체 테스트를 병렬로 실행"}' '│ ◷ 전체 테스트를 병렬로… · 6m'
act '{"command":"cd /a/b && npm test"}' '│ ◷ $ npm test · 6m'
# a command shows without the folder and the variables before it
act '{"command":"S=/a/b; Q=\"x y\" ; cd \"/a/my shop\" && rm -rf build"}' '│ ◷ $ rm -rf build · 6m'
act '{"command":"DEBUG=1 make"}' '│ ◷ $ DEBUG=1 make · 6m'

# what an agent asks for, from the request itself: a subagent's tools that run meanwhile leave it alone. Whether it
# shows is up to cards.jq
hook() { echo "$2" | HERDR_PANE_ID=p1 sh "$here/card.sh" "$1"; }
asks() { hook ask "$1"; hook tool '{"agent_id":"a1","tool_use_id":"u9","tool_name":"Read","tool_input":{"file_path":"/r/notes.md"}}'; hook activity '{"agent_id":"a1"}'
  got=$(jq -r '.pane + " " + .ask' "$T/.local/state/herdr-card/ask-p1"); if [ "$got" = "p1 $2" ]; then echo "ok   $got"; else echo "FAIL want: $2"; echo "      got: $got"; fail=1; fi; }
asks '{"tool_name":"Bash","tool_input":{"command":"cd /r && git push --force","description":"push"}}' '$ git push --force'
asks '{"tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"영어판도 만들까요?"}]}}' '? 영어판도 만들까요?'
long='git -C /r commit -m \"fix(herdr): the guard counts every option and a group closes\" && git push --force origin main'
asks "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"$long\"}}" '$ git -C /r commit -m "fix(herdr): the guard counts every option and a group closes" && git push --force origin main'
asks "{\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"$long && $long\"}}" '$ git -C /r commit -m "fix(herdr): the guard counts every option and a group closes" && git push --force origin main &&…'
asks '{"tool_name":"mcp__x__y","tool_input":{"questions":["a"],"command":["b"]}}' '$ ["b"]'
asks '{"tool_name":"WebFetch","tool_input":{"url":"https://x.dev/a","prompt":"p"}}' 'WebFetch https://x.dev/a'
asks '{"tool_name":"ExitPlanMode","tool_input":{"plan":"p"}}' '? approve the plan'
asks "{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$T/dotfiles/x.sh\"}}" 'Edit ~/dotfiles/x.sh'
asks '{"tool_name":"mcp__github__create_pull_request","tool_input":{"title":"t"}}' 'github: create_pull_request'

# a tool of a minute or more had a row to clear, a shorter one has not, and a subagent'"'"'s tool leaves the row
: > "$T/log"; run='{"tool_use_id":"u2","tool_name":"Bash","tool_input":{"command":"make"}}'; r="$T/.local/state/herdr-card/run-p1"
hook tool "$run"; hook activity '{}'; got="$(cat "$T/log")|$(ls "$r" 2>/dev/null)"
hook tool "$run"; touch -t "$(date -v-6M +%Y%m%d%H%M.%S)" "$r"; hook activity '{"agent_id":"a1"}'; got="$got|$(cat "$T/log")"; hook activity '{}'; got="$got|$(cat "$T/log")"
want='|||pane report-metadata p1 --source user:card --token card_activity='
if [ "$got" = "$want" ]; then echo "ok   an ended tool"; else echo "FAIL ended tool, want: $want"; echo "      got: $got"; fail=1; fi
# of two tools at once, the first to end does not take the row of the other
hook tool "$run"; hook activity '{"tool_use_id":"u1"}'; got=$(head -1 "$r"); hook activity '{"tool_use_id":"u2"}'; got="$got $(ls "$r" 2>/dev/null)"
if [ "$got" = 'u2 ' ]; then echo "ok   two tools at once"; else echo "FAIL two tools: $got"; fail=1; fi
# the end of a turn clears the question of the main agent, not the one of a subagent that still waits
q="$T/.local/state/herdr-card/ask-p1"; hook ask '{"tool_name":"Read"}'; hook activity '{"hook_event_name":"Stop"}'; got=$(ls "$q" 2>/dev/null)
hook ask '{"agent_id":"a1","tool_name":"Read"}'; hook activity '{"hook_event_name":"Stop"}'; got="$got|$(jq -r .ask "$q")"
# the tool it asked about has run, so it is answered; another tool beside it has not answered anything
hook ask '{"tool_name":"Bash","tool_input":{"command":"make"}}'; hook activity '{"tool_use_id":"x","tool_name":"Bash","tool_input":{"command":"ls"}}'; got="$got|$(jq -r .ask "$q")"
hook activity '{"tool_use_id":"y","tool_name":"Bash","tool_input":{"command":"make"}}'; got="$got|$(ls "$q" 2>/dev/null)"
# a subagent that reads the file has not answered whether the main agent may change it
hook ask '{"tool_name":"Edit","tool_input":{"file_path":"/r/m.rs"}}'; hook activity '{"agent_id":"a1","tool_name":"Read","tool_input":{"file_path":"/r/m.rs"}}'; got="$got$(jq -r .ask "$q")"
hook activity '{"tool_name":"Edit","tool_input":{"file_path":"/r/m.rs"}}'; got="$got$(ls "$q" 2>/dev/null)"
hook ask '{"hook_event_name":"Elicitation","message":"Your name"}'; got="$got|$(jq -r .ask "$q")"
hook activity '{"hook_event_name":"Interrupt","reason":"permission_denied"}'; got="$got|$(ls "$q" 2>/dev/null)"
if [ "$got" = '|Read|$ make|Edit /r/m.rs|? Your name|' ]; then echo "ok   questions, asked and answered"; else echo "FAIL questions: $got"; fail=1; fi
# the row of a tool that died with another session does not come back
hook tool "$run"; echo /old.jsonl > "$T/.local/state/herdr-card/transcript-p1"; : > "$T/log"; hook claude-statusline "{\"transcript_path\":\"$T/s.jsonl\"}" ; settle 'card_last='
if [ -f "$r" ]; then echo "FAIL a tool of another session stays"; fail=1; else echo "ok   a tool of another session is forgotten"; fi

# Codex reports for its own card, without the rows of a Claude that was there before, but not when Claude runs
# codex exec in its pane
mkdir -p "$T/.codex"; printf 'model = "gpt"\nmodel_reasoning_effort = "max"\n' > "$T/.codex/config.toml"; f="$T/.local/state/herdr-card/facts-p1"; before=$(cat "$f"); : > "$T/log"
export CLAUDECODE=1; hook codex-session '{"cwd":"/r"}'; got=$([ "$(cat "$f")" = "$before" ] && echo kept); unset CLAUDECODE; hook codex-session '{"cwd":"/r"}'; got="$got $(jq -r .model "$f")"
got="$got $(grep -c 'card_ctx_n= .*card_activity=$' "$T/log")"
if [ "$got" = 'kept gpt 1' ]; then echo "ok   codex in its own pane and inside Claude"; else echo "FAIL codex: $got"; fail=1; fi

# herdr-agent-usage waits until the statusline closes its output, then kills its process group: the text must not
# wait for a slow herdr, and the card must still come
mv "$T/herdr" "$T/herdr.fast"; stub herdr 'sleep .4; exec "$T/herdr.fast" "$@"'; echo 'echo line' > "$T/.local/state/herdr-card/next-statusline"; : > "$T/log"
got=$(perl -MTime::HiRes=time -e 'my $t = time; my $p = open(my $f, "-|") // die; if (!$p) { setpgrp; exec @ARGV } my $o = join "", <$f>; my $d = time - $t; kill -9, $p; print $d < 0.9 ? "in time " : "late ", $o' \
  env HERDR_PANE_ID=p1 sh -c "echo '{\"transcript_path\":\"$T/s.jsonl\"}' | sh '$here/card.sh' claude-statusline")
settle 'card_last='; got="$got $(grep -c 'card_last=' "$T/log")"
if [ "$got" = 'in time line 1' ]; then echo "ok   the statusline does not wait for herdr"; else echo "FAIL statusline: $got"; fail=1; fi
# updates that come while one is still being worked on: the last one counts
stub herdr 'sleep .1; exec "$T/herdr.fast" "$@"'
: > "$T/log"; for c in 34 51 62; do hook claude-statusline "{\"transcript_path\":\"$T/s.jsonl\",\"context_window\":{\"used_percentage\":$c}}" > /dev/null; done
settle 'ctx 62%'; got=$(sed 's/ --token /\n/g' "$T/log" | grep -o '^card_ctx_[a-z]*=ctx [0-9]*' | tail -1); [ -e "$T/.local/state/herdr-card/busy-p1" ] && got="$got, busy file left"
if [ "$got" = 'card_ctx_mid=ctx 62' ]; then echo "ok   the last of three quick updates"; else echo "FAIL last update: $got"; fail=1; fi
mv "$T/herdr.fast" "$T/herdr"; rm "$T/.local/state/herdr-card/next-statusline"

# waiting agents first, then by workspace; a stored question adds to what is known of a session
stub nc 'cat > "$T/view"'; : > "$T/log"; echo '{"pane":"p1","branch":"feat/x"}' > "$T/.local/state/herdr-card/facts-p1"; hook ask '{"tool_name":"Read"}'; ST=blocked sh "$here/card.sh" cards
got="$(jq -r '.params.sort | map((.field | if type == "object" then .token else . end) + " " + .order) | join(", ")' "$T/view") $(grep -c 'display-agent Read.*card_cmd=│ Read .*card_where=│ ⌥ feat/x\|card_cmd=│ Read .*card_where=│ ⌥ feat/x.*display-agent Read' "$T/log")"
want='card_pos asc, state_change_seq desc 1'
if [ "$got" = "$want" ]; then echo "ok   $got"; else echo "FAIL want: $want"; echo "      got: $got"; fail=1; fi

# one activity row while the agent works: its tool, else the first subagent, also while it waits for its own
# background work; a background shell counts while it holds its output file open. At rest, none
S="$T/.local/state/herdr-card"; o="$(cd "$T" && pwd -P)/b1.output"; : > "$o"; printf '%s' "$T/x.jsonl" > "$S/transcript-p1"
echo "{\"type\":\"user\",\"message\":{\"content\":[{\"type\":\"tool_result\",\"tool_use_id\":\"s1\",\"content\":\"Command running in background with ID: b1. Output is being written to: $o. x\"}]}}" > "$T/x.jsonl"
echo '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"s1","name":"Bash","input":{"run_in_background":true,"command":"serve"}}]}}' >> "$T/x.jsonl"
echo '{"text":"Async agent launched successfully. (internal) agentId: ab12"}' >> "$T/x.jsonl"; echo '<task-id>ab12</task-id> <summary>Agent x is waiting on its own background work</summary>' >> "$T/x.jsonl"
mkdir -p "$T/x/subagents"; echo '{"description":"x"}' > "$T/x/subagents/agent-ab12.meta.json"
printf 'u7\nmake\n' > "$S/run-p1"; touch -t "$(date -v-6M +%Y%m%d%H%M.%S)" "$S/run-p1"
rows() { : > "$T/log"; hook session "{\"transcript_path\":\"$T/x.jsonl\"}"; sed 's/ --token /\n/g' "$T/log" | sed -n 's/^card_activity=//p'; }
exec 8> "$o"; got=$(rows); mv "$S/run-p1" "$S/run-off"; got="$got|$(rows)"; exec 8>&-; got="$got|$(export ST=idle; rows)"; rm "$S/run-off"
want='│ ◷ make · 6m ↳1 &1|│ ↳ x · 0m &1|'
if [ "$got" = "$want" ]; then echo "ok   $got"; else echo "FAIL want: $want"; echo "      got: $got"; fail=1; fi

# worktrees: ✓ only for a branch that has commits of its own and is merged
G="$T/repo"; git init -q -b main "$G"; g() { git -C "$G" -c user.name=t -c user.email=t@t "$@" >/dev/null 2>&1; }
g commit --allow-empty -m 0; for b in merged open fresh; do g branch "feat/$b"; done
for b in merged open; do g checkout "feat/$b"; g commit --allow-empty -m "$b"; done; g checkout main; g merge --no-ff feat/merged
wt() { printf '{"is_linked_worktree":true,"path":"/w/%s","branch":"feat/%s"}' "$1" "$1"; }
WTS="$(wt merged),$(wt open),$(wt fresh)"; sed -i '' "s#repo_root\\\\\":\\\\\"/r#repo_root\\\\\":\\\\\"$G#" "$T/herdr"; : > "$T/log"; sh "$here/card.sh" worktrees
got=$(grep ' w1 .*card_wt_1=' "$T/log" | sed 's/ --token /\n/g' | sed -n 's/^card_wt_more=//p')
# a worktree open as a workspace of its own shows there, not in this list
WTS="$WTS,$(wt merged | sed 's/}$/,"open_workspace_id":"w9"}/')"; : > "$T/log"; rm -f "$S/worktrees.stamp"; sh "$here/card.sh" worktrees
got="$got|$(grep ' w1 .*card_wt_1=' "$T/log" | sed 's/ --token /\n/g' | sed -n 's/^card_wt_more=//p')"
want='+3 more · ✓1|+3 more · ✓1'
if [ "$got" = "$want" ]; then echo "ok   $got"; else echo "FAIL want: $want"; echo "      got: $got"; fail=1; fi

# with nothing running, 3m+ of silence in the transcript is told as such
q4="$T/q.jsonl"; echo '{}' > "$q4"; touch -t "$(date -v-4M +%Y%m%d%H%M.%S)" "$q4"
: > "$T/log"; hook session "{\"transcript_path\":\"$q4\"}"; got=$(sed 's/ --token /\n/g' "$T/log" | sed -n 's/^card_activity=//p')
touch -t "$(date -v-12M +%Y%m%d%H%M.%S)" "$q4"; : > "$T/log"; hook session "{\"transcript_path\":\"$q4\"}"; got="$got|$(sed 's/ --token /\n/g' "$T/log" | sed -n 's/^card_activity=//p')"
if [ "$got" = '│ ◷ no output · 4m|│ ! no output · 12m' ]; then echo "ok   $got"; else echo "FAIL silence: $got"; fail=1; fi

# a question left from an earlier block goes once the agent is no longer blocked, unless it has only just come
f="$S/ask-p1"; echo '{"ask":"$ old"}' > "$f"; touch -t "$(date -v-20S +%Y%m%d%H%M.%S)" "$f"
HERDR_PLUGIN_EVENT_JSON='{"data":{"pane_id":"p1","agent_status":"blocked"}}' sh "$here/card.sh" changed; got=$(ls "$f" 2>/dev/null | wc -l | tr -d ' ')
HERDR_PLUGIN_EVENT_JSON='{"data":{"pane_id":"p1","agent_status":"working"}}' sh "$here/card.sh" changed; got="$got$(ls "$f" 2>/dev/null | wc -l | tr -d ' ')"
echo '{"ask":"$ new"}' > "$f"; HERDR_PLUGIN_EVENT_JSON='{"data":{"pane_id":"p1","agent_status":"idle"}}' sh "$here/card.sh" changed; got="$got$(ls "$f" 2>/dev/null | wc -l | tr -d ' ')"
rm -f "$f"; if [ "$got" = '101' ]; then echo "ok   an old question goes"; else echo "FAIL old question: $got"; fail=1; fi

# a background workflow is work under way: its summary takes the row in place of "no output", until it reports back
wfl="$T/wf.jsonl"; printf '%s\n' '{"type":"user","message":{"content":[{"type":"tool_result","content":"Workflow launched in background. Task ID: wabc123\nSummary: Critique the sidebar\nTranscript dir: /x"}]}}' > "$wfl"
touch -t "$(date -v-12M +%Y%m%d%H%M.%S)" "$wfl"; : > "$T/log"; hook session "{\"transcript_path\":\"$wfl\"}"; got=$(sed 's/ --token /\n/g' "$T/log" | sed -n 's/^card_activity=//p')
printf '%s\n' '{"type":"user","message":{"content":"<task-notification>\n<task-id>wabc123</task-id>\n<summary>done</summary>"}}' >> "$wfl"; touch -t "$(date -v-12M +%Y%m%d%H%M.%S)" "$wfl"
: > "$T/log"; hook session "{\"transcript_path\":\"$wfl\"}"; got="$got|$(sed 's/ --token /\n/g' "$T/log" | sed -n 's/^card_activity=//p')"
if [ "$got" = '│ ↳ Critique the sidebar|│ ! no output · 12m' ]; then echo "ok   $got"; else echo "FAIL workflow: $got"; fail=1; fi

# at rest the context shows only from 75%, as the card folds to its title row
ctxs() { : > "$T/log"; ST=$1 hook session "{\"transcript_path\":\"$q4\",\"context_window\":{\"used_percentage\":$2}}"; sed 's/ --token /\n/g' "$T/log" | grep -o '^card_ctx_[a-z]*=.*[^ ]' | paste -sd',' -; }
got="$(ctxs idle 58)|$(ctxs idle 82)|$(ctxs working 58)"
if [ "$got" = '|card_ctx_hi=ctx 82% ▰▰▰▰▱|card_ctx_mid=ctx 58%' ]; then echo "ok   context at rest"; else echo "FAIL context at rest: $got"; fail=1; fi

# the todo row of a Claude Code session: TaskCreate results name each task, TaskUpdate moves it on or deletes it
k="$T/k.jsonl"; r() { printf '{"type":"user","message":{"content":[{"type":"tool_result","content":%s}]}}\n' "$1" >> "$k"; }
u() { printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"TaskUpdate","input":{"taskId":"%s","status":"%s"}}]}}\n' "$1" "$2" >> "$k"; }
: > "$k"; r '"Task #1 created successfully: a"'; r '[{"type":"text","text":"Task #2 created successfully: b c"}]'; r '"Task #3 created successfully: x"'
r '"File created successfully at: /f"'; u 1 completed; u 2 in_progress; u 3 deleted
hook session "{\"transcript_path\":\"$k\"}"; got=$(jq -r .plan "$S/facts-p1")
if [ "$got" = '≡ 2/2 b c' ]; then echo "ok   tasks: $got"; else echo "FAIL tasks: $got"; fail=1; fi

# a workspace in a linked worktree gets no worktree rows while its repo's workspace is open to show them; with that
# one closed it lists them itself
main() { printf '{"is_linked_worktree":false,"path":"/r","branch":"main","open_workspace_id":%s}' "$1"; }
rm -f "$S/worktrees.stamp"; : > "$T/log"; WTS="$(main '"w1"'),$WTS" W2=',"worktree":{"is_linked_worktree":true}' sh "$here/card.sh" worktrees
got="$(grep -c ' w1 .*card_wt_more=+' "$T/log") $(grep -c ' w2 .*card_wt_1= --token card_wt_2= .*card_wt_more=$' "$T/log")"
rm -f "$S/worktrees.stamp"; : > "$T/log"; WTS="$(main null),$WTS" W2=',"worktree":{"is_linked_worktree":true}' sh "$here/card.sh" worktrees
got="$got $(grep -c ' w2 .*card_wt_more=+' "$T/log")"
if [ "$got" = '1 1 1' ]; then echo "ok   a worktree workspace lists no worktrees"; else echo "FAIL worktree workspace: $got"; fail=1; fi

# the turning mark: each working card's request goes out with the next frame in place of @F@; a newer spin, or the end
# of the server's socket, stops it
python3 -c 'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$T/s.sock"
# in a home of its own, and counting only its own requests: a cards run of an earlier test, a second late, would
# rewrite the requests and send its view through the same stand-in
SH="$T/spinhome"; SS="$SH/.local/state/herdr-card"; mkdir -p "$SS"
stub nc 'cat >> "$T/spun"'; printf '%s\n' '{"t":"@F@ a"}' '{"t":"⠀⠀@F@ b"}' > "$SS/spin"
HOME="$SH" HERDR_SOCKET_PATH="$T/s.sock" sh "$here/card.sh" spin &
i=0; until [ "$(grep -c '^{"t"' "$T/spun" 2>/dev/null)" -ge 4 ] || [ $i -ge 50 ]; do /bin/sleep .1; i=$((i + 1)); done; echo 0 > "$SS/spin.pid"; wait
got=$(grep '^{"t"' "$T/spun" | head -4 | paste -sd'|' -)
rm "$T/s.sock" "$T/spun"; HOME="$SH" HERDR_SOCKET_PATH="$T/s.sock" sh "$here/card.sh" spin; got="$got $(grep -c '^{"t"' "$T/spun" 2>/dev/null || echo 0)"
if [ "$got" = '{"t":"⠋ a"}|{"t":"⠀⠀⠋ b"}|{"t":"⠙ a"}|{"t":"⠀⠀⠙ b"} 0' ]; then echo "ok   $got"; else echo "FAIL spin: $got"; fail=1; fi

# alerts for a computer attached over ssh: one line per stop or wait after working, a second later, unless the agent is
# at work again or its pane is in focus; what it asks follows the words
cp "$T/herdr" "$T/herdr.keep"; A="$S/alerts"; rm -f "$A"
stub herdr 'echo "{\"result\":{\"agent\":{\"pane_id\":\"p1\",\"agent\":\"claude\",\"agent_status\":\"$(cat "$T/st")\",\"focused\":$(cat "$T/fo"),\"terminal_title_stripped\":\"결제 tests\"}}}"'
ev() { echo "$1" > "$T/st"; echo "${2:-false}" > "$T/fo"; HERDR_PLUGIN_EVENT_JSON="{\"data\":{\"pane_id\":\"p1\",\"agent_status\":\"$1\"}}" sh "$here/card.sh" alert; }
ev working; ev done; ev idle; /bin/sleep 1.5
# a command with a backslash reaches the line as it is (echo in macOS sh would turn \n into a break)
printf '%s\n' '{"ask":"$ make a\\nb"}' > "$S/ask-p1"; ev working; ev blocked; /bin/sleep 1.5; rm "$S/ask-p1"
ev working; ev done true; /bin/sleep 1.5
ev working; ev done; echo working > "$T/st"; /bin/sleep 1.5
got=$(cut -f2- "$A" | paste -sd'|' - | tr '\t' '/'); got="$got $(cut -f1 "$A" | grep -cv '^[0-9]\{10\}$')"; mv "$T/herdr.keep" "$T/herdr"
if [ "$got" = 'p1/결제 tests/끝났습니다|p1/결제 tests/답을 기다립니다 · $ make a\nb 0' ]; then echo "ok   alerts: $got"; else echo "FAIL alerts: $got"; fail=1; fi

# a turn that ends with a question keeps it for the card; the next turn that does not, drops it
c="$T/c.jsonl"; printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{}}]}}' \
  '{"type":"assistant","message":{"content":[{"type":"text","text":"다 고쳤습니다.\n\n**PR을 지금 열까요?**\n"}]}}' > "$c"
hook activity "{\"hook_event_name\":\"Stop\",\"transcript_path\":\"$c\"}"; got=$(jq -r .said "$S/said-p1" 2>/dev/null)
printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"text","text":"끝났습니다."}]}}' >> "$c"
hook activity "{\"hook_event_name\":\"Stop\",\"transcript_path\":\"$c\"}"; got="$got|$(ls "$S/said-p1" 2>/dev/null)"
if [ "$got" = 'PR을 지금 열까요?|' ]; then echo "ok   closing question: $got"; else echo "FAIL closing question: $got"; fail=1; fi

# configure adds the card's hooks once and leaves everybody else's alone; uninstall takes only its own away
mkdir -p "$T/.claude"; echo '{"model":"opus","hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo mine"}]}]},"statusLine":{"type":"command","command":"old line"}}' > "$T/.claude/settings.json"
j() { jq -r '[(.hooks | to_entries[] | .key + ":" + ([.value[].hooks[].command | if test("card.sh") then "card" else . end] | join("+"))), .model, (.statusLine.command | if test("card.sh") then "card" else . end)] | join(" ")' "$T/.claude/settings.json"; }
sh "$here/card.sh" configure >/dev/null; sh "$here/card.sh" configure >/dev/null; got=$(j); sh "$here/card.sh" uninstall >/dev/null; got="$got / $(j)"
want='Stop:echo mine+card PreToolUse:card PermissionRequest:card Elicitation:card PostToolUse:card Interrupt:card opus card / Stop:echo mine opus old line'
if [ "$got" = "$want" ]; then echo "ok   $got"; else echo "FAIL want: $want"; echo "      got: $got"; fail=1; fi

# after a restart of herdr, an agent that is only there again has not finished anything
: > "$T/.local/state/herdr-card/worked-p1"; sh "$here/card.sh" started; if [ -e "$T/.local/state/herdr-card/worked-p1" ]; then echo "FAIL started keeps old work"; fail=1; else echo "ok   started forgets old work"; fi

# the iPhone alert: one per stretch of work, only while nobody is at a terminal, readable only with the secret
secret=0123456789abcdef0123456789abcdef
stub sleep '/bin/sleep .05'
stub stat 'cat "$HOME/input"'
stub ps 'echo "ttys001 00:$(( $(cat "$HOME/now") - $(cat "$HOME/attached") )) herdr$(cat "$HOME/how" 2>/dev/null)"'
stub date 'cat "$HOME/now"'
stub herdr '[ -e "$HOME/gone" ] && exit 1; echo "{\"result\":{\"agent\":{\"agent\":\"$(cat "$HOME/agent" 2>/dev/null || echo claude)\",\"agent_status\":\"$(cat "$HOME/status")\",\"state_change_seq\":$(cat "$HOME/seq"),\"terminal_title_stripped\":\"PII 성능\"}}}"'
stub curl 'for a; do case "$a" in ciphertext=*) c=${a#*=} ;; iv=*) iv=${a#*=} ;; https:*) u=$a ;; esac; done
hex() { printf %s "$1" | xxd -p -c 64; }
echo "$u $(echo "$c" | openssl enc -d -aes-256-cbc -K "$(hex '$secret')" -iv "$(hex "$iv")" -base64 -A | jq -r "[.title, .body] | join(\"|\")")" >> "$HOME/sent"'
url=https://bark.example/KEY
# phone <name> <want> <step> ... : each case in its own home and on its own clock, all at once. A step is a
# state herdr reports, "input"/"attached"/"now" and seconds from the start (last key press an hour ago), "unpaired",
# or "moved" for a change of state meanwhile, "resumed" for one that herdr has made but not reported yet, "gone"
# for an agent whose process has ended, "asks" for a command it wants to run, "codex" for
# another agent, "heeler" when the only client is the iPhone app, which attaches to one agent.
phone() {
  (
    name=$1 want=$2 HOME="$T/phone-$1"; export HOME; shift 2
    mkdir -p "$HOME/.config/herdr"; : > "$HOME/sent"; echo 7 > "$HOME/seq"; echo done > "$HOME/status"; echo 100000 > "$HOME/now"; echo 96400 > "$HOME/input"; echo 90000 > "$HOME/attached"
    printf '%s\n%s\n' "$url" "$secret" > "$HOME/.config/herdr/phone"
    for e; do case "$e" in unpaired) rm "$HOME/.config/herdr/phone" ;; moved) echo 8 > "$HOME/seq" ;;
      resumed) echo working > "$HOME/status" ;; settled) echo done > "$HOME/status" ;; gone) : > "$HOME/gone" ;;
      asks) mkdir -p "$HOME/.local/state/herdr-card"; echo '{"pane":"p1","ask":"$ git push --force"}' > "$HOME/.local/state/herdr-card/ask-p1" ;;
      input* | attached* | now*) echo $((100000 + ${e##*[a-z]})) > "$HOME/${e%[-+]*}" ;;
      heeler) echo " agent attach p2" > "$HOME/how" ;;
      codex) echo codex > "$HOME/agent" ;;
      *) [ "$e" != blocked ] || echo blocked > "$HOME/status"; HERDR_PLUGIN_EVENT_JSON="{\"data\":{\"pane_id\":\"p1\",\"agent_status\":\"$e\"}}" sh "$here/card.sh" phone ;; esac; done
    # an expected alert may take a while on a busy Mac; then, or when none is expected, time for a wrong one
    i=0; while [ -n "$want" ] && [ ! -s "$HOME/sent" ] && [ $i -lt 100 ]; do /bin/sleep .1; i=$((i + 1)); done; /bin/sleep 2
    got=$(paste -sd';' - < "$HOME/sent")
    if [ "$got" = "$want" ]; then echo "ok   phone, $name: ${got:-nothing}"; else echo "FAIL phone, $name, want: $want, got: $got"; fi
  ) >> "$T/phone.out" &
}
phone 'not set up' '' unpaired working done
phone 'away' "$url PII 성능|끝났습니다" working done done idle
phone 'away, asked' "$url PII 성능|답을 기다립니다" working blocked
phone 'away, Codex asks after a Claude session' "$url PII 성능|답을 기다립니다" asks codex working blocked
phone 'away, asked for a command' "$url PII 성능|답을 기다립니다;$ git push --force" working asks blocked
phone 'left right after it stopped' "$url PII 성능|끝났습니다" input-5 working done input+30 now+300
phone 'stayed after it stopped' '' input-5 working done input+90 now+300
phone 'left a minute ago' '' input-60 working done
# a client counts as touched the moment it attaches, also when ssh reconnects by itself
phone 'only reconnected after it stopped' "$url PII 성능|끝났습니다" working done attached+90 input+91 now+300
phone 'typing to another agent in Heeler' "$url PII 성능|끝났습니다" heeler input-5 working done input+90 now+100
phone 'attached and typed after it stopped' '' input-5 working done attached+90 input+120 now+310
phone 'working again' '' input-5 working done moved now+300
phone 'opened, never worked' '' idle
phone 'working again before the stop was handled' '' working resumed done
phone 'working again before the stop was handled, then done' "$url PII 성능|끝났습니다" working resumed done settled done
phone 'process gone' '' working gone done
wait; cat "$T/phone.out"; [ "$(grep -c '^ok' "$T/phone.out")" = 16 ] || fail=1
exit $fail
