#!/bin/sh
# herdr-card: the parts of the agent card herdr and other plugins can't see.
# Claude and Codex know their model, effort, context, running subagents and the command awaiting
# approval; this script reports them as pane metadata ($card_* tokens).
# Titles, ages, settle and state counts come from herdr-agent-inbox; the icon font and
# Codex context from herdr-agent-usage.
#
#   card.sh claude-statusline        Claude statusLine: report, then run the statusline it replaced
#   card.sh tool | notify | activity    Claude PreToolUse / Notification / PostToolUse+Stop hooks
#   card.sh todo-open | todo-popup   prefix+t: the focused agent's todo list in a split under it
#   card.sh group                    agents panel grouped by workspace, a header on each group (statusline, plugin events)
#   card.sh worktrees [--throttle]   every worktree of each workspace, and how far its branch is from origin, for the Spaces panel (statusline, plugin events, usage)
#   card.sh usage                    this Mac's CPU, memory and free disk on top of the Spaces panel (config.toml, every 10 s)
#   card.sh codex-session            Codex SessionStart hook
#   card.sh configure | uninstall    plugin actions: add or remove the Claude and Codex hooks
here=$(cd "$(dirname "$0")" && pwd)
state="$HOME/.local/state/herdr-card"
mkdir -p "$state"
usage_state="$HOME/.local/state/herdr/plugins/herdr-agent-usage"

# meter <used percent> -> "▰▱▱▱▱ 27%" (5 cells: "blocked · ctx ▰▰▰▰▰ 100%" fits 31 columns)
meter() {
  n=$(( ($1 * 5 + 50) / 100 )); [ "$n" -gt 5 ] && n=5
  bar=""; i=0
  while [ $i -lt 5 ]; do
    if [ $i -lt "$n" ]; then bar="${bar}▰"; else bar="${bar}▱"; fi
    i=$((i + 1))
  done
  printf '%s %s%%' "$bar" "$1"
}

# level <used percent> -> n | mid (50%+) | hi (75%+) | crit (90%+)
level() {
  if [ "$1" -ge 90 ]; then echo crit; elif [ "$1" -ge 75 ]; then echo hi; elif [ "$1" -ge 50 ]; then echo mid; else echo n; fi
}

# publish k=v ... for this pane; an empty value clears the token
publish() {
  [ -n "$HERDR_PANE_ID" ] || return 0
  n=$#
  while [ "$n" -gt 0 ]; do set -- "$@" --token "$1"; shift; n=$((n - 1)); done
  herdr pane report-metadata "$HERDR_PANE_ID" --source user:card "$@" >/dev/null 2>&1
}

# level_tokens <name> <level> <text>: exactly one of card_<name>_n / _mid / _hi / _crit carries the text,
# so each level gets its own colour
level_tokens() {
  for l in n mid hi crit; do
    if [ "$l" = "$2" ]; then printf 'card_%s_%s=%s\n' "$1" "$l" "$3"; else printf 'card_%s_%s=\n' "$1" "$l"; fi
  done
}

ctx_tokens() { level_tokens ctx "$(level "$1")" "ctx $(meter "$1")"; }

# branch <dir> -> "⎇ feat/herdr-card" | "⎇ 3f2a1c9" (detached) | nothing outside a repo, cut to 31 columns
branch() {
  b=$(git -C "$1" branch --show-current 2>/dev/null) || return 0
  [ -n "$b" ] || b=$(git -C "$1" rev-parse --short HEAD 2>/dev/null) || return 0
  printf '%s' "$b" | jq -Rr 'if length > 29 then .[0:28] + "…" else . end | "⎇ " + .'
}

# dur <seconds> -> 12m | 1h05m
dur() {
  if [ "$1" -lt 3600 ]; then echo "$(($1 / 60))m"; else printf '%dh%02dm\n' $(($1 / 3600)) $(($1 % 3600 / 60)); fi
}

# subagents <meta.json of the first running subagent> <running count> -> "↳ #11 WinDivert SNI · 12m +1":
# its description cut to fit 31 columns, how long it has run (since its meta.json was created), +N more
subagents() {
  [ "$2" -gt 0 ] || return 0
  more=""; [ "$2" -gt 1 ] && more=" +$(($2 - 1))"
  born=$(stat -f %B "$1" 2>/dev/null) || { echo "↳ bg $2"; return 0; }
  jq -r --arg tail " · $(dur $(( $(date +%s) - born )))$more" '(29 - ($tail | length)) as $w
    | .description | (if length > $w then .[0:$w - 1] + "…" else . end) | "↳ " + . + $tail' "$1" 2>/dev/null || echo "↳ bg $2"
}

# doing <transcript> <running subagents> -> "⏱ $ npm test · 6m" | "no output 4m" | nothing: what the
# main agent has done for 1m+, for the activity row. A tool runs from its PreToolUse (run-<pane>, written
# by the tool hook) until its result reaches the transcript, which also covers an Esc that skips
# PostToolUse. "no output" is 3m+ without a transcript write: long thinking or a hung API call alike.
# ponytail: "no output" stays off while subagents or background shells run; their rows already show
# the session is busy.
doing() {
  now=$(date +%s); run="$state/run-$HERDR_PANE_ID"
  if [ -f "$run" ] && ! grep -qF "\"tool_use_id\":\"$(head -1 "$run")\"" "$1" 2>/dev/null; then
    t=$(( now - $(stat -f %m "$run") ))
    [ "$t" -ge 60 ] && sed -n 2p "$run" | jq -Rr --arg tail " · $(dur "$t")" '(29 - ($tail | length)) as $w
      | (if length > $w then .[0:$w - 1] + "…" else . end) | "⏱ " + . + $tail'
  elif [ "$2" -eq 0 ] && [ -f "$1" ]; then
    t=$(( now - $(stat -f %m "$1") ))
    [ "$t" -ge 180 ] && echo "no output $(dur "$t")"
  fi
}

# running_subagents <transcript> -> ids of background subagents launched and not yet reported back.
# The transcript's task-notification decides, because Claude often never sets "finished" in meta.json;
# A subagent whose own turn ended while its shells or monitors run gets a notification saying it "is
# waiting on its own background work", and meta.json says "finished":true already; it is done only
# once its latest notification says otherwise. "finished":true decides only without any notification,
# for subagents that died with a previous process before a resume.
running_subagents() {
  [ -f "$1" ] || return 0
  done_ids=$(echo none; { grep -F '<task-id>' "$1"
      grep -l '"finished":true' "${1%.jsonl}"/subagents/*.meta.json 2>/dev/null | sed 's/.*agent-\(.*\)\.meta\.json/finished \1/'; } |
    perl -ne 'if (/^finished (\w+)$/) { $f{$1} = 1 } else { while (/<task-id>([0-9a-f]+)<\/task-id>.*?<summary>([^<]*)/g) { $s{$1} = $2 } }
      END { for (keys %s) { print "$_\n" unless $s{$_} =~ /is waiting on its own background work/ }
        for (keys %f) { print "$_\n" unless exists $s{$_} } }')
  grep -o '"text":"Async agent launched successfully[^)]*)[^a]*agentId: [0-9a-f]*' "$1" | sed 's/.*agentId: //' | awk '!seen[$0]++' | grep -vxF -e "$done_ids"
}

# running_shells <transcript> -> "<output file>\t<tool_use_id>" per background shell (Bash
# run_in_background) still running, oldest first. A shell holds its output file open while it runs, so
# lsof decides; that also drops a shell that died with a previous process before a resume, which never
# reports back. Shells already reported back (done or killed) skip the lsof. Matching the tool_result's
# opening skips the same text quoted inside other output.
running_shells() {
  [ -f "$1" ] || return 0
  done_ids=$(grep -o '<task-id>[0-9a-z]*</task-id>' "$1" | sed 's/<[^>]*>//g' | tr '\n' ' ')
  left=$(grep -F '"content":"Command running in background with ID: ' "$1" | jq -r --arg done " $done_ids" '
    .message.content[]? | select(.type? == "tool_result" and (.content | type) == "string")
    | (.content | capture("^Command running in background with ID: (?<id>[0-9a-z]+)\\. Output is being written to: (?<f>\\S+\\.output)")) as $m
    | select($done | contains(" " + $m.id + " ") | not) | $m.f + "\t" + .tool_use_id' 2>/dev/null)
  [ -n "$left" ] || return 0
  # shellcheck disable=SC2046
  open=$(lsof -Fn $(printf '%s\n' "$left" | cut -f1) 2>/dev/null | sed -n 's/^n//p')
  printf '%s\n' "$left" | while IFS='	' read -r f id; do
    printf '%s\n' "$open" | grep -qxF "$f" && printf '%s\t%s\n' "$f" "$id"
  done
}

# shell_row <transcript> <running_shells output> -> "$ Run the test suite · 6m +1": the oldest running
# shell's description (else its command) cut to fit 31 columns, how long it has run (since its output
# file was created), +N more
shell_row() {
  [ -n "$2" ] || return 0
  n=$(printf '%s\n' "$2" | grep -c .)
  more=""; [ "$n" -gt 1 ] && more=" +$((n - 1))"
  f=$(printf '%s\n' "$2" | head -1 | cut -f1); id=$(printf '%s\n' "$2" | head -1 | cut -f2)
  born=$(stat -f %B "$f" 2>/dev/null) || born=$(date +%s)
  grep -F "\"id\":\"$id\"" "$1" | jq -r --arg id "$id" --arg tail " · $(dur $(( $(date +%s) - born )))$more" '
    .message.content[]? | select(.type? == "tool_use" and .id == $id) | .input | (.description // .command) | gsub("\\s+"; " ")
    | (29 - ($tail | length)) as $w | (if length > $w then .[0:$w - 1] + "…" else . end) | "$ " + . + $tail' 2>/dev/null | head -1
}

# plan <transcript> -> "☰ 5/8" (or "☰ 8/8 done"), then "✔ | ▸ | ○ <step>" per step: the todo list the
# Claude app shows, replayed from its update_plan calls (items replaces the list, advance moves to the
# next pending step, done/start mark steps by their 1-based number)
plan() {
  [ -f "$1" ] || return 0
  grep '"name":"mcp__ccd_turn__update_plan"' "$1" | jq -rs '
    def mark($i; $s): if $i >= 1 and $i <= length then .[$i - 1].status = $s else . end;
    reduce (.[] | select(.type == "assistant") | .message.content[]? | select(.type == "tool_use" and .name == "mcp__ccd_turn__update_plan") | .input) as $in ([];
      if $in.items then $in.items
      elif $in.advance then
        (map(.status) | index("in_progress")) as $c | (if $c then .[$c].status = "completed" else . end)
        | ([to_entries[] | select(.key > ($c // -1) and .value.status == "pending") | .key] | first) as $n
        | (if $n then .[$n].status = "in_progress" else . end)
      else reduce ($in.done // [])[] as $i (.; mark($i; "completed")) | if $in.start then mark($in.start; "in_progress") else . end
      end)
    | select(length > 0)
    | (map(.status) | index("in_progress")) as $c
    | (if $c then "☰ \($c + 1)/\(length)" else "☰ \(map(select(.status == "completed")) | length)/\(length) done" end),
      (.[] | ({completed: "✔", in_progress: "▸"}[.status] // "○") + " " + .content)' 2>/dev/null
}

# alert <title> <body>: a desktop notification (OSC 9) on every terminal attached to herdr, at the desk
# or over SSH. herdr's own delivery sends OSC 99, which Ghostty ignores, and herdr drops OSC 9 a pane
# prints, so this writes to each client's tty. Ghostty hides it while its window is focused.
alert() {
  msg=$(printf '%s: %s' "$1" "$2" | tr -d '\000-\037')
  for t in $(ps -axo tty=,command= | awk '$1 != "??" && $2 ~ /(^|\/)herdr$/ { print $1 }'); do
    printf '\033]9;%s\007' "$msg" > "/dev/$t" 2>/dev/null
  done
}

# notify_once <key> <active 0|1> <body> <title>: one notification when <key> goes from active to
# inactive. The marker <key>-<pane> exists while active and keeps the body it had, used when <body> is
# empty at the end; mv lets only one concurrent statusline run claim it.
notify_once() {
  m="$state/$1-$HERDR_PANE_ID"
  if [ "$2" = 1 ]; then printf '%s' "$3" > "$m"
  elif mv "$m" "$m.done" 2>/dev/null; then
    alert "$4" "${3:-$(cat "$m.done")}"
  fi
}

# resets_in <epoch> -> 2h11m | 4d3h
resets_in() {
  d=$(( $1 - $(date +%s) )); [ "$d" -lt 0 ] && d=0
  if [ "$d" -ge 86400 ]; then echo "$((d / 86400))d$((d % 86400 / 3600))h"; else echo "$((d / 3600))h$((d % 3600 / 60))m"; fi
}

# hooks <file> <event> <arg> ... : the card hook entries configure adds
CARD_CMD="sh $here/card.sh"
claude_hooks='PreToolUse:tool|Notification:notify|PostToolUse:activity|Stop:activity'

strip_card_hooks() {  # drop every hook entry that runs card.sh
  jq '.hooks = ((.hooks // {}) | with_entries(.value |= map(select(([.hooks[]?.command] | map(test("card\\.sh")) | any) | not)) | select(.value | length > 0)))' "$1"
}

# save <file> <json>: replace <file>, but never with nothing (jq printed nothing because it failed to read <file>)
save() {
  [ -n "$2" ] || { echo "herdr-card: could not read $1, left it unchanged"; return 1; }
  printf '%s\n' "$2" > "$1.tmp" && mv "$1.tmp" "$1"
}

case "$1" in
claude-statusline)
  input=$(cat)
  if [ -n "$HERDR_PANE_ID" ]; then
    model=$(printf '%s' "$input" | jq -r '.model.display_name // empty')
    effort=$(printf '%s' "$input" | jq -r '.effort.level // empty')
    ctx=$(printf '%s' "$input" | jq -r '.context_window.used_percentage // 0 | floor')
    transcript=$(printf '%s' "$input" | jq -r '.transcript_path // empty')
    dir=$(printf '%s' "$input" | jq -r '.workspace.current_dir // .cwd // empty')
    (
      # quota alarm on the card only at 90%+, so its row stays hidden otherwise
      alarm=""
      for w in five_hour:5h seven_day:7d; do
        u=$(printf '%s' "$input" | jq -r ".rate_limits.${w%%:*}.used_percentage // 0 | floor")
        r=$(printf '%s' "$input" | jq -r ".rate_limits.${w%%:*}.resets_at // empty")
        [ "$u" -ge 90 ] && alarm="${alarm:+$alarm  }quota ${w#*:} $u%${r:+ ↻$(resets_in "$r")}"
      done
      IFS='
'
      # shellcheck disable=SC2046
      pane=$(herdr pane get "$HERDR_PANE_ID" 2>/dev/null)
      tab=$(printf '%s' "$pane" | jq -r '.result.pane.tab_id')
      tab=$(herdr tab list 2>/dev/null | jq -r --arg t "$tab" '.result.tabs[] | select(.tab_id == $t) | .label')
      ids=$(running_subagents "$transcript")
      bg=$(printf '%s' "$ids" | grep -c .)
      sh_list=$(running_shells "$transcript")
      shells=$(printf '%s' "$sh_list" | grep -c .)
      shrow=$(shell_row "$transcript" "$sh_list")
      notify_once shell $((shells > 0)) "${shrow#\$ }" "Shells done${tab:+ · tab $tab}"
      sub=$(subagents "${transcript%.jsonl}/subagents/agent-$(printf '%s\n' "$ids" | head -1).meta.json" "$bg")
      notify_once bg $((bg > 0)) "${sub#↳ }" "Subagents done${tab:+ · tab $tab}"
      # todo marker on the card while steps remain; the transcript path is kept for the todo popup.
      # Notify once when every step is completed ("8/8 done"), naming the last step; "5/8 done" means
      # no step is in progress yet steps remain, so the plan neither runs nor ends.
      list=$(plan "$transcript")
      todo=$(printf '%s\n' "$list" | head -1)
      case "$todo" in
        "") ;;
        *" done")
          n=${todo% done}; n=${n##* }
          last=$(printf '%s\n' "$list" | tail -1)
          [ "${n%/*}" = "${n#*/}" ] && notify_once plan 0 "${last#✔ }" "Plan done${tab:+ · tab $tab}"
          todo="" ;;
        *) notify_once plan 1 "$todo" "" ;;
      esac
      printf '%s' "$transcript" > "$state/transcript-$HERDR_PANE_ID"
      # the quota is the account's, so group shows it on one card only
      printf '%s' "$alarm" > "$state/quota"
      # the activity row, only while herdr shows the pane working (a tool cut off by Esc then reads idle)
      act=""; [ "$(printf '%s' "$pane" | jq -r '.result.pane.agent_status')" = working ] && act=$(doing "$transcript" $((bg + shells)))
      # where the session and those subagents work now, read by the worktrees command; herdr's cwd for the
      # pane stays where Claude was started
      # shellcheck disable=SC2046
      printf '%s\n' "$dir" $(for id in $ids; do tail -n 20 "${transcript%.jsonl}/subagents/agent-$id.jsonl" 2>/dev/null | grep -o '"cwd":"[^"]*"' | tail -1 | cut -d'"' -f4; done) > "$state/wt-$HERDR_PANE_ID"
      publish "card_icon=$(printf '\356\206\240')" "card_tab=${tab:+tab $tab}" "card_model=${model% (*}" "card_effort=$effort" "card_branch=$(branch "$dir")" $(ctx_tokens "$ctx") "card_activity=$act" "card_bg=$sub" "card_shell=$shrow" "card_todo=$todo"
      sh "$here/card.sh" group
      sh "$here/card.sh" worktrees --throttle
    ) &
  fi
  next=$(cat "$state/next-statusline" 2>/dev/null)
  [ -n "$next" ] && printf '%s' "$input" | sh -c "$next"
  ;;
tool)
  # remember what is about to run, in case it stops for approval (a subagent's tool too)
  [ -n "$HERDR_PANE_ID" ] || exit 0
  in=$(cat)
  printf '%s' "$in" | jq -r '"$ " + (.tool_input.command // .tool_input.file_path // .tool_input.url // .tool_name) | gsub("\\s+"; " ") | if length > 30 then .[0:29] + "…" else . end' \
    > "$state/cmd-$HERDR_PANE_ID" 2>/dev/null
  # the main agent's tool in flight, for the activity row: its tool_use_id, then the command; the file's
  # mtime is its start. Subagents run in the same process and fire these hooks with agent_id set.
  printf '%s' "$in" | jq -e '.agent_id == null' >/dev/null 2>&1 &&
    { printf '%s' "$in" | jq -r .tool_use_id; cat "$state/cmd-$HERDR_PANE_ID"; } > "$state/run-$HERDR_PANE_ID"
  ;;
notify)
  # show the remembered command only while it waits for approval
  [ -n "$HERDR_PANE_ID" ] || exit 0
  kind=$(jq -r '.notification_type // (if (.message // "" | test("permission"; "i")) then "permission_prompt" else "" end)')
  if [ "$kind" = permission_prompt ]; then
    publish "card_cmd=$(cat "$state/cmd-$HERDR_PANE_ID" 2>/dev/null)"
  fi
  ;;
activity)
  [ -n "$HERDR_PANE_ID" ] || exit 0
  # the main agent's tool or turn ended; a subagent's tool leaves the activity row alone
  in=$(cat)
  if printf '%s' "$in" | jq -e '.agent_id == null' >/dev/null 2>&1; then
    rm -f "$state/run-$HERDR_PANE_ID"; publish "card_cmd=" "card_activity="
    # a turn that ends while subagents or background shells still run is a pause, not the end of the
    # work; it resumes when they report, and the turn after that notifies
    t=$(printf '%s' "$in" | jq -r '.transcript_path // empty')
    if printf '%s' "$in" | jq -e '.hook_event_name == "Stop"' >/dev/null 2>&1 &&
      [ -z "$(running_subagents "$t")$(running_shells "$t")" ]; then
      alert "Claude done" "$(herdr agent get "$HERDR_PANE_ID" 2>/dev/null | jq -r '.result.agent.terminal_title_stripped // empty')"
    fi
  else
    publish "card_cmd="
  fi
  ;;
todo-open)
  # a split under the focused pane keeps the list next to its agent; a popup centres on the whole tab
  pane=$(herdr pane list 2>/dev/null | jq -r '.result.panes[] | select(.focused) | .pane_id')
  herdr plugin pane open --plugin herdr-card --entrypoint todo --placement split --target-pane "$pane" --direction down --focus >/dev/null 2>&1
  ;;
todo-popup)
  pane=$(printf '%s' "$HERDR_PLUGIN_CONTEXT_JSON" | jq -r '.focused_pane_id // empty')
  list=$(plan "$(cat "$state/transcript-$pane" 2>/dev/null)")
  title=$(herdr agent get "$pane" 2>/dev/null | jq -r '.result.agent.terminal_title_stripped // empty')
  e=$(printf '\033')
  printf '\n  %s[1m%s%s[0m\n\n' "$e" "${title:-todo}" "$e"
  if [ -n "$list" ]; then
    printf '%s\n' "$list" | awk -v e="$e" 'NR == 1 { print "  " e "[38;5;147m" $0 e "[0m\n"; next }
      /^✔/ { print "  " e "[2m" $0 e "[0m"; next } /^▸/ { print "  " e "[1;33m" $0 e "[0m"; next } { print "  " $0 }'
  else
    echo "  이 세션에는 todo list가 없습니다."
  fi
  printf '\n  %s[2m아무 키나 누르면 닫힙니다%s[0m' "$e" "$e"
  stty raw -echo 2>/dev/null; dd bs=1 count=1 >/dev/null 2>&1; stty sane 2>/dev/null
  ;;
group)
  # herdr-agent-inbox's Inbox view sorts agents by rank across workspaces and re-sets it on every reconnect,
  # so set a view that groups by workspace first, on every run. Every card opens with a rule row: the
  # group's head, its lowest-rank card (blocked first), gets the "━━ EDR ━━━" header and card_head=0 pins
  # it on top of the group; the others get a light "┄┄┄" rule that recedes behind the group's.
  printf '%s\n' '{"id":"card:view","method":"agent.view.set","params":{"source":"user:card","label":"Spaces","sort":[{"field":"workspace_order","order":"asc"},{"field":{"token":"card_head"},"order":"asc"},{"field":{"token":"rank"},"order":"asc"},{"field":"state_change_seq","order":"desc"}]}}' |
    nc -U -w 2 "${HERDR_SOCKET_PATH:-$HOME/.config/herdr/herdr.sock}" >/dev/null 2>&1
  wss=$(herdr workspace list 2>/dev/null)
  labels=$(printf '%s' "$wss" | jq -c '[.result.workspaces[] | {(.workspace_id): .label}] | add')
  order=$(printf '%s' "$wss" | jq -c '[.result.workspaces[].workspace_id]')
  panes=$(herdr pane list 2>/dev/null)
  printf '%s' "$panes" | jq -r --argjson ws "${labels:-null}" '
    [.result.panes[] | select(.agent)] | group_by(.workspace_id)[]
    | (min_by(.tokens.rank // "9").pane_id) as $h | .[]
    | (if .pane_id == $h then "0" else "1" end) as $head
    | (if $head == "0" then ("━━ " + ($ws[.workspace_id] // .workspace_id) + " ") | . + ("━" * ([31 - length, 1] | max)) else "┄" * 31 end) as $group
    | select(.tokens.card_head != $head or (.tokens.card_group // "") != $group)
    | [.pane_id, $head, $group] | @tsv' |
    while IFS='	' read -r pane head group; do
      herdr pane report-metadata "$pane" --source user:card --token "card_head=$head" --token "card_group=$group" >/dev/null 2>&1
    done
  # the quota alarm (written by claude-statusline) on the topmost Claude card only, cleared on the rest
  printf '%s' "$panes" | jq -r --argjson order "${order:-[]}" --arg q "$(cat "$state/quota" 2>/dev/null)" '
    [.result.panes[] | select(.agent == "claude")]
    | (sort_by(.workspace_id as $w | [($order | indices($w)[0] // 999), (.tokens.card_head // "1"), (.tokens.rank // "9")]) | first.pane_id) as $top
    | .[] | (if .pane_id == $top then $q else "" end) as $want
    | select((.tokens.card_quota // "") != $want) | [.pane_id, $want] | @tsv' |
    while IFS='	' read -r pane want; do
      herdr pane report-metadata "$pane" --source user:card --token "card_quota=$want" >/dev/null 2>&1
    done
  ;;
worktrees)
  # every linked worktree of each workspace's repo as Spaces rows card_wt_1..10 (+ card_wt_more):
  #   ● in use: a pane's cwd, a Claude session or its running subagent is inside it
  #   ✓ merged: its branch has a commit of its own and is in the main checkout's HEAD or origin/HEAD
  #   ○ neither
  # and card_sync, the branch against its upstream as of the last fetch: "587 behind origin, 1 to push"
  stamp="$state/worktrees.stamp"
  [ "$2" = --throttle ] && [ -f "$stamp" ] && [ $(( $(date +%s) - $(stat -f %m "$stamp") )) -lt 20 ] && exit 0
  : > "$stamp"
  IFS='
'
  panes=$(herdr pane list 2>/dev/null)
  busy=$( { printf '%s' "$panes" | jq -r '.result.panes[] | .cwd, .foreground_cwd | values'
    for p in $(printf '%s' "$panes" | jq -r '.result.panes[] | select(.agent) | .pane_id'); do cat "$state/wt-$p" 2>/dev/null; done; } | sort -u)
  for ws in $(herdr workspace list 2>/dev/null | jq -r '.result.workspaces[].workspace_id'); do
    list=$(herdr worktree list --workspace "$ws" 2>/dev/null)
    root=$(printf '%s' "$list" | jq -r '.result.source.repo_root // empty')
    rows=$(printf '%s' "$list" | jq -r '.result.worktrees[]? | select(.is_linked_worktree) | .path + "\t" + (.branch // (.path | split("/") | last))' |
      while IFS='	' read -r path branch; do
        m="1 ○"
        # a branch just created from HEAD is in HEAD too; its reflog shows whether it ever moved past "branch: Created"
        if git -C "$root" reflog show --format=%gs "refs/heads/$branch" -- 2>/dev/null | grep -qv '^branch: Created' &&
          { git -C "$root" merge-base --is-ancestor "$branch" HEAD 2>/dev/null || git -C "$root" merge-base --is-ancestor "$branch" origin/HEAD 2>/dev/null; }; then m="2 ✓"; fi
        for b in $busy; do case "$b" in ("$path" | "$path"/*) m="0 ●" ;; esac; done
        echo "$m $branch"
      done | sort | cut -c3-)
    # the first pane's directory, as herdr picks the branch it shows; worktree list names the main checkout
    # even for a workspace in a linked worktree. With an empty path git -C would read the repo this script
    # runs in, hence /dev/null.
    dir=$(printf '%s' "$panes" | jq -r --arg ws "$ws" '[.result.panes[] | select(.workspace_id == $ws) | .cwd][0] // empty')
    sync=$(git -C "${dir:-/dev/null}" rev-list --left-right --count 'HEAD...@{upstream}' 2>/dev/null |
      awk '{ if ($2) s = $2 " behind origin"; if ($1) s = s (s ? ", " : "") $1 " to push"; print s }')
    set -- --token "card_sync=$sync"
    k=1
    while [ $k -le 10 ]; do set -- "$@" --token "card_wt_$k=$(printf '%s\n' "$rows" | sed -n "${k}p")"; k=$((k + 1)); done
    n=$(printf '%s' "$rows" | grep -c .)
    more=""; [ "$n" -gt 10 ] && more="+$((n - 10)) more"
    herdr workspace report-metadata "$ws" --source user:card "$@" --token "card_wt_more=$more" >/dev/null 2>&1
  done
  ;;
usage)
  # row 0 of the Spaces panel: this Mac's usage on the first workspace, a light rule on the others. herdr
  # indents every row but a space's first, so without the rule the names would not line up.
  # The tokens expire after 30 s, so numbers from a stopped updater disappear instead of going stale.
  # iostat's columns are 3 wide and touch at 100 ("  0  0100"), so cut idle by position
  cpu=$((100 - $(iostat -n0 -w 2 -c 2 | tail -1 | cut -c7-9)))
  # used as Activity Monitor counts it: app memory + wired + compressed
  mem=$(vm_stat | awk -v total="$(sysctl -n hw.memsize)" '/page size of/ { size = $8 } /^Anonymous/ { a = $3 } /^Pages purgeable/ { p = $3 }
    /wired down/ { w = $4 } /occupied by compressor/ { c = $5 } END { printf "%.0f", (a - p + w + c) * size * 100 / total }')
  disk=$(df -g "$HOME" | awk 'END { print $4 }')
  cpu_lv=n; [ "$cpu" -ge 90 ] && cpu_lv=mid
  # macOS fills memory on purpose, so its own pressure level decides, not the percentage
  case "$(sysctl -n kern.memorystatus_vm_pressure_level)" in 4) mem_lv=crit ;; 2) mem_lv=mid ;; *) mem_lv=n ;; esac
  # under 40 GB free this Mac stops responding
  disk_lv=n; [ "$disk" -lt 60 ] && disk_lv=mid; [ "$disk" -lt 40 ] && disk_lv=crit
  # one alert on the way down; back at 60 it is armed again, so free space hovering at 40 stays quiet
  if [ $disk_lv = n ]; then rm -f "$state/disk-low"
  elif [ $disk_lv = crit ] && [ ! -f "$state/disk-low" ]; then : > "$state/disk-low"; alert "Disk low" "${disk}G free"; fi
  IFS='
'
  row=$(level_tokens cpu $cpu_lv "cpu $cpu%"; level_tokens mem $mem_lv "mem $mem%"; level_tokens disk $disk_lv "${disk}G free"; echo card_rule=)
  # a worktree workspace nested under its repo gets no rule: herdr draws its "└─" on row 0
  for ws in $(herdr workspace list 2>/dev/null | jq -r '.result.workspaces | to_entries[]
    | select(.key == 0 or .value.worktree.is_linked_worktree != true) | .value.workspace_id'); do
    set --
    for t in $row; do set -- "$@" --token "$t"; done
    herdr workspace report-metadata "$ws" --source user:card --ttl-ms 30000 "$@" >/dev/null 2>&1
    row=$(level_tokens cpu; level_tokens mem; level_tokens disk; echo "card_rule=┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄┄")
  done
  # with every agent idle nothing else refreshes the branch and worktree rows
  sh "$here/card.sh" worktrees --throttle
  ;;
codex-session)
  # ponytail: Codex reports only at SessionStart, so a branch switched later shows on the next session
  dir=$(jq -r '.cwd // empty')
  cfg="$HOME/.codex/config.toml"
  model=$(sed -n 's/^model *= *"\(.*\)"/\1/p' "$cfg" | head -1)
  effort=$(sed -n 's/^model_reasoning_effort *= *"\(.*\)"/\1/p' "$cfg" | head -1)
  ctx=$(jq -r '.context.used_percent // 0 | floor' "$usage_state/codex-app-server.json" 2>/dev/null || echo 0)
  IFS='
'
  # shellcheck disable=SC2046
  publish "card_icon=$(printf '\356\206\241')" "card_model=${model:-codex}" "card_effort=$effort" "card_branch=$(branch "${dir:-$PWD}")" $(ctx_tokens "$ctx")
  ;;
configure)
  s="$HOME/.claude/settings.json"; x="$HOME/.codex/hooks.json"
  # keep the settings from before the first configure; a later run must not overwrite them
  [ -f "$state/claude-settings.before-configure.json" ] || cp "$s" "$state/claude-settings.before-configure.json"
  # the statusline card.sh hands its input on to; never record card.sh itself or herdr-agent-usage's wrapper
  current=$(jq -r '.statusLine.command // empty' "$s")
  case "$current" in
    *card.sh* | *herdr-agent-usage*) ;;
    "") ;;
    *) printf '%s' "$current" > "$state/next-statusline" ;;
  esac
  hooks=$(strip_card_hooks "$s")
  IFS='|'
  for h in $claude_hooks; do
    hooks=$(printf '%s' "$hooks" | jq --arg ev "${h%%:*}" --arg c "$CARD_CMD ${h#*:} || true" \
      '.hooks[$ev] = ((.hooks[$ev] // []) + [{"hooks": [{"type": "command", "command": $c, "timeout": 5}]}])')
  done
  case "$current" in
    *herdr-agent-usage*) echo "herdr-agent-usage already wraps the statusline: point its original at '$CARD_CMD claude-statusline' by running its uninstall, then this configure, then its configure" ;;
    *) hooks=$(printf '%s' "$hooks" | jq --arg c "$CARD_CMD claude-statusline" '.statusLine = {"type": "command", "command": $c}') ;;
  esac
  save "$s" "$hooks" || exit 1
  if [ -f "$x" ]; then
    [ -f "$state/codex-hooks.before-configure.json" ] || cp "$x" "$state/codex-hooks.before-configure.json"
    save "$x" "$(strip_card_hooks "$x" | jq --arg c "$CARD_CMD codex-session || true" \
      '.hooks.SessionStart = ((.hooks.SessionStart // []) + [{"hooks": [{"type": "command", "command": $c, "timeout": 5}]}])')" || exit 1
  fi
  echo "herdr-card hooks installed"
  ;;
uninstall)
  s="$HOME/.claude/settings.json"; x="$HOME/.codex/hooks.json"
  out=$(strip_card_hooks "$s")
  next=$(cat "$state/next-statusline" 2>/dev/null)
  if jq -e '.statusLine.command // "" | test("card\\.sh")' "$s" >/dev/null; then
    if [ -n "$next" ]; then out=$(printf '%s' "$out" | jq --arg c "$next" '.statusLine = {"type": "command", "command": $c}')
    else out=$(printf '%s' "$out" | jq 'del(.statusLine)'); fi
  fi
  save "$s" "$out" || exit 1
  if [ -f "$x" ]; then save "$x" "$(strip_card_hooks "$x")" || exit 1; fi
  echo "herdr-card hooks removed"
  ;;
esac
