#!/bin/sh
# test.sh: card.sh against stubbed iostat, vm_stat, sysctl, df, ps and herdr: the usage row at each colour
# threshold, the low-disk alert, and which worktrees count as in use
here=$(cd "$(dirname "$0")" && pwd)
export T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export HOME="$T" PATH="$T:$PATH"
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
"workspace list") echo "{\"result\":{\"workspaces\":[{\"workspace_id\":\"w1\"},{\"workspace_id\":\"w2\"}]}}" ;;
"pane list") echo "{\"result\":{\"panes\":[{\"pane_id\":\"p1\",\"workspace_id\":\"w1\",\"agent\":\"claude\",\"cwd\":\"/r\"},{\"pane_id\":\"p2\",\"workspace_id\":\"w1\",\"cwd\":\"/r\"}]}}" ;;
"worktree list") echo "{\"result\":{\"source\":{\"repo_root\":\"/r\"},\"worktrees\":[$WTS]}}" ;;
*) echo "$*" >> "$T/log" ;;
esac'
fail=0
# check <iostat's us sy id> <pressure level> <free GB> <non-empty tokens the first workspace must get>
check() {
  : > "$T/log"
  CPU=$1 PRESSURE=$2 DISK=$3 sh "$here/card.sh" usage
  got=$(grep ' w1 .*--ttl-ms 30000 ' "$T/log" | sed 's/ --token /\n/g' | grep '=.' | paste -sd' ' -)
  if [ "$got" = "$4" ]; then echo "ok   $got"; else echo "FAIL want: $4"; echo "      got: $got"; fail=1; fi
}
check '  0  0100' 1 157 'card_cpu_n=cpu 0% card_mem_n=mem 72% card_disk_n=157G free'
check ' 80  9 11' 1 60 'card_cpu_n=cpu 89% card_mem_n=mem 72% card_disk_n=60G free'
check ' 80 10 10' 2 59 'card_cpu_mid=cpu 90% card_mem_mid=mem 72% card_disk_mid=59G free'
check ' 76 24  0' 4 40 'card_cpu_mid=cpu 100% card_mem_crit=mem 72% card_disk_mid=40G free'
check '  4  4 92' 1 39 'card_cpu_n=cpu 8% card_mem_n=mem 72% card_disk_crit=39G free'
# the other workspace gets the rule, and its usage tokens cleared in case it was first until now
grep ' w2 .*--ttl-ms 30000 ' "$T/log" | grep -q ' card_cpu_n= .* card_disk_crit= --token card_rule=┄\{28\}$' || { echo "FAIL rule on w2: $(grep ' w2 ' "$T/log")"; fail=1; }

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
i=0; until grep -q ' w1 .*card_wt_1=' "$T/log" || [ $i -ge 50 ]; do sleep .1; i=$((i + 1)); done
got=$(grep ' w1 .*card_wt_1=' "$T/log" | sed 's/ --token /\n/g' | grep '^card_wt_.*=.' | paste -sd' ' -)
want='card_wt_1=● feat/a card_wt_2=● feat/b card_wt_3=○ feat/c'
if [ "$got" = "$want" ]; then echo "ok   $got"; else echo "FAIL want: $want"; echo "      got: $got"; fail=1; fi

# herdr alone says when an agent has stopped: it reads the whole screen, and a finished subagent, shell or
# todo list only means that Claude goes on with the result. None of these may alert.
settle() { i=0; until grep -q "$1" "$T/log" || [ $i -ge 50 ]; do sleep .1; i=$((i + 1)); done; sleep .3; }
plan='{"type":"assistant","message":{"content":[{"type":"tool_use","name":"mcp__ccd_turn__update_plan","input":{"items":[{"content":"a","status":"%s"}]}}]}}\n'
status() { : > "$T/log"; echo "{\"transcript_path\":\"$T/s.jsonl\",\"workspace\":{\"current_dir\":\"/r/a\"}}" | HERDR_PANE_ID=p1 sh "$here/card.sh" claude-statusline; settle 'card_todo='; cat "$T/log" >> "$T/all"; }
: > "$T/all"; : > "$T/tty"
# shellcheck disable=SC2059
printf "$plan" in_progress >> "$T/s.jsonl"; status
grep -q 'card_bg=↳ x' "$T/all" || { echo "FAIL the subagent is not on the card"; fail=1; }
echo '{"text":"<task-id>ab12</task-id> <summary>Agent x completed</summary>"}' >> "$T/s.jsonl"
# shellcheck disable=SC2059
printf "$plan" completed >> "$T/s.jsonl"; status
echo "{\"hook_event_name\":\"Stop\",\"transcript_path\":\"$T/s.jsonl\"}" | HERDR_PANE_ID=p1 sh "$here/card.sh" activity
got="$(grep '^notification' "$T/all" "$T/log")$(tr -d '\033\007' < "$T/tty")"
if [ -z "$got" ]; then echo "ok   no alert for a finished subagent, todo list or turn"; else echo "FAIL alerts: $got"; fail=1; fi

# the quota of each window the account reports, "!" from 90%, on the top Claude card
quota() {
  : > "$T/log"; echo "{\"transcript_path\":\"$T/s.jsonl\",\"rate_limits\":$1}" | HERDR_PANE_ID=p1 sh "$here/card.sh" claude-statusline; settle 'card_quota='
  got=$(sed -n 's/.*--token card_quota=//p' "$T/log" | head -1)
  if [ "$got" = "$2" ]; then echo "ok   $got"; else echo "FAIL want: $2"; echo "      got: $got"; fail=1; fi
}
in2h=$(( $(date +%s) + 7890 )); in4d=$(( $(date +%s) + 385230 ))
quota "{\"seven_day\":{\"used_percentage\":38,\"resets_at\":$in4d}}" 'quota 7d 38% ↻4d11h'
quota "{\"five_hour\":{\"used_percentage\":42.6,\"resets_at\":$in2h},\"seven_day\":{\"used_percentage\":93,\"resets_at\":$in4d}}" '5h 42% ↻2h11m · !7d 93% ↻4d11h'
exit $fail
