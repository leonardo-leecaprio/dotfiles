#!/bin/sh
# herdr-card: the parts of the agent card herdr and other plugins can't see.
# Claude and Codex know their model, effort, context, running subagents and the command awaiting
# approval; this script reports them as pane metadata ($card_* tokens).
# Ages, settle and unread come from herdr-agent-inbox, the icon font from herdr-agent-usage.
#
#   card.sh claude-statusline        Claude statusLine: report (card.sh session), then run the statusline it replaced
#   card.sh tool | ask | activity    Claude PreToolUse / PermissionRequest+Elicitation / PostToolUse+Stop+Interrupt hooks
#   card.sh wt-popup                 prefix+/: every worktree of the workspace in focus, in a popup
#   card.sh todo-open | todo-popup   prefix+t: the focused agent's todo list in a split under it
#   card.sh cards                    every card's title, place in its group and folding, by cards.jq (statusline, plugin events, usage)
#   card.sh worktrees [--throttle]   the worktrees in use of each workspace, and a count of the rest, for the Spaces panel (statusline, plugin events, usage)
#   card.sh spin                     the turning mark in front of each working card's title (started with herdr; usage restarts it)
#   card.sh usage                    this Mac's CPU, memory and free disk, on top of the Spaces panel (config.toml, every 10 s)
#   card.sh mac-space                make the workspace that shows it, once per machine
#   card.sh board [again]            the agent board (board.py) in a tab of that workspace; again: only if the tab is there
#   card.sh codex-session            Codex SessionStart hook
#   card.sh phone-setup <Bark URL>   pair the iPhone: store its key, send a first alert
#   card.sh started                  herdr's server started (plugin startup)
#   card.sh changed                  an agent's state changed: phone, cards, worktrees (plugin event)
#   card.sh phone                    alert the phone when an agent stops while nobody is at a terminal
#   card.sh alert                    a line in $state/alerts when an agent stops or waits, for remote-fonts.sh's mini
#   card.sh configure | uninstall    plugin actions: add or remove the Claude and Codex hooks
here=$(cd "$(dirname "$0")" && pwd)
state="$HOME/.local/state/herdr-card"
mkdir -p "$state"
# text <jq program> [jq options and files]: jq with the column-aware helpers of card-text.jq (jq looks in the current
# folder first, so the name is one that no project has)
text() { prog=$1; shift; jq -L "$here" "include \"card-text\"; $prog" "$@"; }
# put <file>: write stdin to it in one step, so nobody reads half of it
put() { cat > "$state/new.$$" && mv "$state/new.$$" "$1"; }
# spin_up: start card.sh spin unless it runs, in a process group of its own, so the end of the command that started it
# does not end it. After a restart the pid in the file may be another process's
spin_up() {
  ps -p "$(cat "$state/spin.pid" 2>/dev/null)" -o command= 2>/dev/null | grep -q 'card\.sh spin' ||
    { set -m; (sh "$here/card.sh" spin >/dev/null 2>&1 &); set +m; }
}

# what: a tool call in one line: the question it asks, a shell command without the folder changes and variables
# before it, or the tool and what it works on ("Edit ~/r/m.rs", "github: create_pr"), with ~ for the home folder. ask: as
# much of it as four rows of a card hold
what='def what: ((.tool_input.questions[0]?.question? // .message | strings | "? " + .)
    // if .tool_name == "ExitPlanMode" then "? approve the plan"
      elif .tool_input.command then "$ " + (.tool_input.command | tostring)
      else [(.tool_name // "tool" | if startswith("mcp__") then ltrimstr("mcp__") | sub("__"; ": ") else . end),
        (.tool_input | objects | .file_path // .notebook_path // .url // .query | strings)] | join(" ") end)
  | ($ENV.HOME // "") as $home | if $home == "" then . else split($home + "/") | join("~/") end
  | gsub("\\s+"; " ") | sub("^\\$ (([A-Za-z_][A-Za-z0-9_]*=(\"[^\"]*\"|[^ ;&\"]*)|cd (\"[^\"]*\"|[^ ;&\"]+)) ?(&&|;) ?)+"; "$ ");
  def ask: what | if length > 120 then .[0:119] + "…" else . end;'

# meter <used percent> -> "ctx 27% ▰▱▱▱▱"; a row that runs out of room loses the bar first
meter() {
  n=$(( ($1 * 5 + 50) / 100 )); [ "$n" -gt 5 ] && n=5
  bar=""; i=0
  while [ $i -lt 5 ]; do
    if [ $i -lt "$n" ]; then bar="${bar}▰"; else bar="${bar}▱"; fi
    i=$((i + 1))
  done
  printf 'ctx %s%% %s' "$1" "$bar"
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

ctx_tokens() { level_tokens ctx "$(level "$1")" "$(meter "$1")"; }

# branch <dir> -> feat/herdr-card | 3f2a1c9 (detached) | nothing outside a repo
branch() {
  b=$(git -C "$1" branch --show-current 2>/dev/null) || return 0
  [ -n "$b" ] || b=$(git -C "$1" rev-parse --short HEAD 2>/dev/null) || return 0
  printf '%s' "$b"
}

# facts <branch> <model> <effort> <plan> [ultra]: what cards.jq needs to know about this session
facts() {
  jq -cn '$ARGS.positional as [$pane, $branch, $model, $effort, $plan, $ultra] | {$pane, $branch, $model, $effort, $plan, $ultra}' \
    --args "$HERDR_PANE_ID" "$@" | put "$state/facts-$HERDR_PANE_ID"
}

# dur <seconds> -> 12m | 1h05m
dur() {
  if [ "$1" -lt 3600 ]; then echo "$(($1 / 60))m"; else printf '%dh%02dm\n' $(($1 / 3600)) $(($1 % 3600 / 60)); fi
}

# subagents <meta.json of the first running subagent> <running count> [shells] -> "│ ↳ #11 WinDivert SNI · 12m +1 &2":
# its description, how long it has run (since its meta.json was created), +N more, then the shells
subagents() {
  [ "$2" -gt 0 ] || return 0
  more=""; [ "$2" -gt 1 ] && more=" +$(($2 - 1))"
  born=$(stat -f %B "$1" 2>/dev/null) || { echo "│ ↳ bg $2$3"; return 0; }
  text '"↳ " + (.description | gsub("\\s+"; " ")) | line($tail)' -r --arg tail " · $(dur $(( $(date +%s) - born )))$more$3" "$1" 2>/dev/null || echo "│ ↳ bg $2$3"
}

# doing <transcript> <running subagents> [counts] -> "│ ◷ Run the tests · 6m ↳2 &1" | "│ ◷ no output · 4m" | nothing:
# what the main agent has done for 1m+, for the activity row, with the counts of what runs beside it. A tool runs from its PreToolUse (run-<pane>, written
# by the tool hook) until its result reaches the transcript, which also covers an Esc that skips
# PostToolUse. "no output" is 3m+ without a transcript write: long thinking or a hung API call alike; from 10m it is
# more likely the latter, and the row says so with "!".
# ponytail: "no output" stays off while subagents or background shells run; the row shows them instead.
doing() {
  now=$(date +%s); run="$state/run-$HERDR_PANE_ID"
  # a result is near the end; the longest line of a real transcript had 1.6 MB
  if [ -f "$run" ] && ! tail -c 4000000 "$1" 2>/dev/null | grep -qF "\"tool_use_id\":\"$(head -1 "$run")\""; then
    t=$(( now - $(stat -f %m "$run") ))
    [ "$t" -ge 60 ] && sed -n 2p "$run" | text '"◷ " + . | line($tail)' -Rr --arg tail " · $(dur "$t")$3"
  elif [ "$2" -eq 0 ] && [ -f "$1" ]; then
    t=$(( now - $(stat -f %m "$1") ))
    if [ "$t" -ge 600 ]; then echo "│ ! no output · $(dur "$t")"; elif [ "$t" -ge 180 ]; then echo "│ ◷ no output · $(dur "$t")"; fi
  fi
}

# scan <transcript> -> its lines that running_subagents, running_shells, shell_row and plan look for. A
# transcript grows to tens of MB, and one pass of perl takes a fifth of the time of a grep -o.
scan() {
  LC_ALL=C perl -ne 'print if /<task-id>|Async agent launched successfully|Workflow launched in background|Command running in background with ID: |"run_in_background":true|mcp__ccd_turn__update_plan|"name":"(TodoWrite|TaskUpdate)"|created successfully: |"type":"ultra_effort_e/' "$1" 2>/dev/null
}

# running_workflows <scan> -> "↳ <summary>" per background workflow launched and not yet reported back: its
# notification names its task id, whatever the outcome
running_workflows() {
  grep -o 'Workflow launched in background\. Task ID: [0-9a-z]*\\nSummary: [^"\\]*' "$1" | sed 's/.*Task ID: \([0-9a-z]*\)\\nSummary: /\1 /' |
    while IFS=' ' read -r id summary; do grep -qF "<task-id>$id</task-id>" "$1" || printf '↳ %s\n' "$summary"; done
}

# running_subagents <transcript> <its scan> -> ids of background subagents launched and not yet reported back.
# The transcript's task-notification decides, because Claude often never sets "finished" in meta.json;
# A subagent whose own turn ended while its shells or monitors run gets a notification saying it "is
# waiting on its own background work", and meta.json says "finished":true already; it is done only
# once its latest notification says otherwise. "finished":true decides only without any notification,
# for subagents that died with a previous process before a resume.
running_subagents() {
  done_ids=$(echo none; { grep -F '<task-id>' "$2"
      grep -l '"finished":true' "${1%.jsonl}"/subagents/*.meta.json 2>/dev/null | sed 's/.*agent-\(.*\)\.meta\.json/finished \1/'; } |
    perl -ne 'if (/^finished (\w+)$/) { $f{$1} = 1 } else { while (/<task-id>([0-9a-f]+)<\/task-id>.*?<summary>([^<]*)/g) { $s{$1} = $2 } }
      END { for (keys %s) { print "$_\n" unless $s{$_} =~ /is waiting on its own background work/ }
        for (keys %f) { print "$_\n" unless exists $s{$_} } }')
  grep -o '"text":"Async agent launched successfully[^)]*)[^a]*agentId: [0-9a-f]*' "$2" | sed 's/.*agentId: //' | awk '!seen[$0]++' | grep -vxF -e "$done_ids"
}

# running_shells <scan> -> "<output file>\t<tool_use_id>" per background shell (Bash
# run_in_background) still running, oldest first. A shell holds its output file open while it runs, so
# lsof decides; that also drops a shell that died with a previous process before a resume, which never
# reports back. Shells already reported back (done or killed) skip the lsof. Matching the tool_result's
# opening skips the same text quoted inside other output.
running_shells() {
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

# shell_row <scan> <running_shells output> -> "│ & Run the test suite · 6m +1": the oldest running
# shell's description (else its command), how long it has run (since its output file was created), +N more
shell_row() {
  [ -n "$2" ] || return 0
  n=$(printf '%s\n' "$2" | grep -c .)
  more=""; [ "$n" -gt 1 ] && more=" +$((n - 1))"
  f=$(printf '%s\n' "$2" | head -1 | cut -f1); id=$(printf '%s\n' "$2" | head -1 | cut -f2)
  born=$(stat -f %B "$f" 2>/dev/null) || born=$(date +%s)
  grep -F "\"id\":\"$id\"" "$1" | text '.message.content[]? | select(.type? == "tool_use" and .id == $id) | .input
    | "& " + ((.description // .command) | gsub("\\s+"; " ")) | line($tail)' -r --arg id "$id" --arg tail " · $(dur $(( $(date +%s) - born )))$more" 2>/dev/null | head -1
}

# plan <transcript or its scan> -> "≡ 5/8" (or "≡ 8/8 done"), then "✓ | ▸ | ○ <step>" per step: the session's todo
# list, replayed in order from Claude Code's task tools (a TaskCreate result names the new task's number and
# subject, TaskUpdate sets its status), its older TodoWrite (the whole list each time), or the Claude app's
# update_plan (items replaces the list, advance moves to the next pending step, done/start mark steps by their
# 1-based number)
plan() {
  [ -f "$1" ] || return 0
  grep -E '"name":"(mcp__ccd_turn__update_plan|TodoWrite|TaskUpdate)"|created successfully: ' "$1" | jq -rs '
    def mark($i; $s): if $i >= 1 and $i <= length then .[$i - 1].status = $s else . end;
    def task: if type == "string" then . else map(.text? // empty) | join("") end
      | split("\n")[0] | capture("^Task #(?<id>[0-9]+) created successfully: (?<content>.+)$");
    reduce (.[] | .message.content[]? | objects
        | if .type == "tool_use" then {tool: .name, in: .input} elif .type == "tool_result" then {tool: "TaskCreate", in: (.content | task)}? else empty end
      ) as $e ([];
      $e.in as $in
      | if $e.tool == "mcp__ccd_turn__update_plan" then
          if $in.items then $in.items
          elif $in.advance then
            (map(.status) | index("in_progress")) as $c | (if $c then .[$c].status = "completed" else . end)
            | ([to_entries[] | select(.key > ($c // -1) and .value.status == "pending") | .key] | first) as $n
            | (if $n then .[$n].status = "in_progress" else . end)
          else reduce ($in.done // [])[] as $i (.; mark($i; "completed")) | if $in.start then mark($in.start; "in_progress") else . end
          end
        elif $e.tool == "TodoWrite" then $in.todos // [] | map({content, status})
        elif $e.tool == "TaskCreate" then . + [{id: $in.id, content: $in.content, status: "pending"}]
        elif $e.tool == "TaskUpdate" then ($in.taskId | tostring) as $id
          | if $in.status == "deleted" then map(select(.id != $id))
            else map(if .id == $id then .status = ($in.status // .status) | .content = ($in.subject // .content) else . end) end
        else . end)
    | select(length > 0)
    | (map(.status) | index("in_progress")) as $c
    | (if $c then "≡ \($c + 1)/\(length)" else "≡ \(map(select(.status == "completed")) | length)/\(length) done" end),
      (.[] | ({completed: "✓", in_progress: "▸"}[.status] // "○") + " " + .content)' 2>/dev/null
}

# busy_dirs <pane list> -> the directories where a pane, a Claude session or its running subagent is
busy_dirs() {
  { printf '%s' "$1" | jq -r '.result.panes[] | .cwd, .foreground_cwd | values'
    for p in $(printf '%s' "$1" | jq -r '.result.panes[] | select(.agent) | .pane_id'); do cat "$state/wt-$p" 2>/dev/null; done; } | sort -u
}

# wt_rows <worktree list> <busy dirs> -> "● | ✓ | ○ <branch>" per linked worktree that is not open as a workspace of its
# own: in use, merged, neither, in that order (see worktrees). Splits on newlines, so set IFS to one first
wt_rows() {
  root=$(printf '%s' "$1" | jq -r '.result.source.repo_root // empty')
  printf '%s' "$1" | jq -r '.result.worktrees[]? | select(.is_linked_worktree and .open_workspace_id == null) | .path + "\t" + (.branch // (.path | split("/") | last))' |
    while IFS='	' read -r path branch; do
      m="1 ○"
      # a branch just created from HEAD is in HEAD too; its reflog shows whether it ever moved past "branch: Created"
      if git -C "$root" reflog show --format=%gs "refs/heads/$branch" -- 2>/dev/null | grep -qv '^branch: Created' &&
        { git -C "$root" merge-base --is-ancestor "$branch" HEAD 2>/dev/null || git -C "$root" merge-base --is-ancestor "$branch" origin/HEAD 2>/dev/null; }; then m="2 ✓"; fi
      for b in $2; do case "$b" in ("$path" | "$path"/*) m="0 ●" ;; esac; done
      echo "$m $branch"
    done | sort | cut -c3-
}

# push <title> <body> <id>: an alert on the iPhone, through the Bark app; it replaces an earlier one with that id,
# so one that is sent twice shows once. Encrypted here with the secret typed
# into the app, so neither Bark's server nor Apple can read it. $phone holds the app's URL and the secret.
phone="$HOME/.config/herdr/phone"
push() {
  { read -r url; read -r secret; } < "$phone" || return 1
  iv=$(openssl rand -hex 8)
  text=$(jq -cn --arg t "$1" --arg b "$2" '{title: $t, body: $b, group: "herdr"}' |
    openssl enc -aes-256-cbc -K "$(printf %s "$secret" | xxd -p -c 64)" -iv "$(printf %s "$iv" | xxd -p -c 64)" -base64 -A) || return 1
  curl -fsS -m 10 --retry 5 --retry-all-errors --retry-max-time 300 --data-urlencode "ciphertext=$text" --data-urlencode "iv=$iv" --data-urlencode "id=$3" "$url" >/dev/null
}

# last_input -> when a key was last pressed in any terminal attached to herdr, over SSH too; 0 with none.
# Attaching touches the terminal by itself, also when ssh reconnects with nobody there, so a client's first
# 5 seconds do not count. Heeler attaches to one agent (herdr agent attach), and sees no alert for the others.
last_input() {
  now=$(date +%s)
  ps -axo tty=,etime=,command= | awk '$1 != "??" && $3 ~ /(^|\/)herdr$/ && $4 !~ /^(agent|terminal)$/ { n = split($2, t, /[-:]/); print $1, t[n] + 60 * t[n-1] + 3600 * t[n-2] + 86400 * t[n-3] }' |
    while read -r t up; do a=$(stat -f %a "/dev/$t" 2>/dev/null) && [ "$a" -gt $((now - up + 5)) ] && echo "$a"; done |
    sort -n | awk '{ n = $1 } END { print n + 0 }'
}

# say <agent json> <pane> <glue> -> the words of an alert: what the agent waits for, or that it has finished
say() {
  case "$(printf '%s' "$1" | jq -r '.result.agent | .agent_status + " " + .agent')" in
    "blocked claude") printf '%s\n' "답을 기다립니다$(jq -r --arg glue "$3" '$glue + .ask' "$state/ask-$2" 2>/dev/null)" ;;
    blocked*) printf '%s\n' "답을 기다립니다" ;;
    *) printf '%s\n' "끝났습니다" ;;
  esac
}

# hooks <file> <event> <arg> ... : the card hook entries configure adds
CARD_CMD="sh $here/card.sh"
claude_hooks='PreToolUse:tool|PermissionRequest:ask|Elicitation:ask|PostToolUse:activity|Stop:activity|Interrupt:activity'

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
    # the newest input waits in a file, and one run per pane takes it from there: on a busy Mac runs would pile up,
    # an older one could finish last, and the last update must not get lost
    newest="$state/input-$HERDR_PANE_ID"; busy="$state/busy-$HERDR_PANE_ID"
    printf '%s' "$input" | put "$newest"
    # apart from this process group and its output: herdr-agent-usage waits until the output closes, 2 seconds at
    # most, then kills the group and, if that was late, shows no statusline at all
    set -m
    kill -0 "$(cat "$busy" 2>/dev/null)" 2>/dev/null || {
      (
        while mv "$newest" "$newest.now"; do sh "$here/card.sh" session < "$newest.now"; sh "$here/card.sh" cards; done
        rm -f "$busy" "$newest.now"
        sh "$here/card.sh" worktrees --throttle
      ) >/dev/null 2>&1 &
      echo $! > "$busy"
    }
    set +m
  fi
  next=$(cat "$state/next-statusline" 2>/dev/null)
  [ -n "$next" ] && printf '%s' "$input" | sh -c "$next"
  ;;
session)
  # one statusline input: what only this session knows
  input=$(cat)
  { read -r model; read -r effort; read -r ctx; read -r transcript; read -r dir; } <<E
$(printf '%s' "$input" | jq -r '.model.display_name // "", .effort.level // "", (.context_window.used_percentage // 0 | floor), .transcript_path // "", .workspace.current_dir // .cwd // ""')
E
  IFS='
'
  # shellcheck disable=SC2046
  status=$(herdr pane get "$HERDR_PANE_ID" 2>/dev/null | jq -r '.result.pane.agent_status')
  # a tool or question of another session in this pane never reports its end
  [ "$(cat "$state/transcript-$HERDR_PANE_ID" 2>/dev/null)" = "$transcript" ] || rm -f "$state/run-$HERDR_PANE_ID" "$state/ask-$HERDR_PANE_ID"
  scan="$state/scan-$HERDR_PANE_ID"; scan "$transcript" > "$scan"
  ids=$(running_subagents "$transcript" "$scan")
  # background workflows count with the subagents: their agents work while the main agent waits
  wf=$(running_workflows "$scan")
  bg=$(printf '%s\n%s' "$ids" "$wf" | grep -c .)
  sh_list=$(running_shells "$scan")
  shells=$(printf '%s' "$sh_list" | grep -c .)
  shrow=$(shell_row "$scan" "$sh_list")
  # one activity row: the main agent's tool (from 1m), else the first subagent, else the oldest shell; what runs
  # beside it as counts, "↳2 &1"
  more=""; [ "$shells" -gt 0 ] && more=" &$shells"
  if [ -n "$ids" ]; then sub=$(subagents "${transcript%.jsonl}/subagents/agent-$(printf '%s\n' "$ids" | head -1).meta.json" "$bg" "$more")
  elif [ -n "$wf" ]; then sub=$(printf '%s\n' "$wf" | head -1 | text 'line($tail)' -Rr --arg tail "$([ "$bg" -gt 1 ] && echo " +$((bg - 1))")$more")
  else sub=""; fi
  [ "$bg" -gt 0 ] && more=" ↳$bg$more"
  # the current step of the todo list while steps remain; the transcript path is kept for the todo popup
  todo=$(plan "$scan" | awk 'NR == 1 { if (/ done$/) exit; n = $0 } /^▸ / { print n " " substr($0, index($0, " ") + 1); n = ""; exit } END { if (n) print n }')
  # ultracode: Claude Code notes in the transcript when it goes on and off, and the last note counts. A quoted note has
  # its quotes escaped, so it does not match
  ultra=$(grep -o '"type":"ultra_effort_e[a-z]*"' "$scan" | tail -1); case "$ultra" in *enter*) ultra=1 ;; *) ultra="" ;; esac
  rm -f "$scan"
  printf '%s' "$transcript" > "$state/transcript-$HERDR_PANE_ID"
  # the activity row, only while herdr shows the pane working: a tool cut off by Esc then reads idle, and a card at
  # rest gets no more updates, so its row would freeze
  act=""; [ "$status" = working ] && { act=$(doing "$transcript" $((bg + shells)) "$more"); act=${act:-${sub:-$shrow}}; }
  # where the session and those subagents work now, read by the worktrees command; herdr's cwd for the
  # pane stays where Claude was started
  # shellcheck disable=SC2046
  printf '%s\n' "$dir" $(for id in $ids; do tail -n 20 "${transcript%.jsonl}/subagents/agent-$id.jsonl" 2>/dev/null | grep -o '"cwd":"[^"]*"' | tail -1 | cut -d'"' -f4; done) > "$state/wt-$HERDR_PANE_ID"
  facts "$(branch "$dir")" "${model% (*}" "$effort" "$todo" "$ultra"
  # at rest only a context of 75%+ shows: the card folds to its title row
  case "$status" in working | blocked) ctxt=$(ctx_tokens "$ctx") ;; *) [ "$ctx" -ge 75 ] && ctxt=$(ctx_tokens "$ctx") || ctxt=$(level_tokens ctx) ;; esac
  publish $ctxt "card_activity=$act"
  ;;
tool)
  # the main agent's tool in flight, for the activity row: its tool_use_id, then what it does in words, else the
  # command; the file's mtime is its start. Subagents run in the same process and fire these hooks with agent_id set.
  [ -n "$HERDR_PANE_ID" ] || exit 0
  run=$(jq -r "$what"' select(.agent_id == null) | .tool_use_id, (.tool_input.description // what | tostring | gsub("\\s+"; " ") | .[0:80])')
  [ -z "$run" ] || printf '%s\n' "$run" | put "$state/run-$HERDR_PANE_ID"
  ;;
ask)
  # what an agent, or a subagent of it, wants an answer to; cards.jq shows it while herdr calls the agent blocked
  [ -n "$HERDR_PANE_ID" ] || exit 0
  jq -c --arg pane "$HERDR_PANE_ID" "$what"' {$pane, ask: ask, by: [.agent_id, .tool_name], sub: (.agent_id != null)}' | put "$state/ask-$HERDR_PANE_ID"
  ;;
activity)
  [ -n "$HERDR_PANE_ID" ] || exit 0
  in=$(cat); run="$state/run-$HERDR_PANE_ID"; ask="$state/ask-$HERDR_PANE_ID"
  # a question is answered when the tool it was about has run, or refused (Interrupt), or with the turn; then a
  # subagent may still wait
  [ -f "$ask" ] && printf '%s' "$in" | jq -e --slurpfile ask "$ask" "$what"' $ask[0] as $a
    | if .hook_event_name == "Stop" then $a.sub | not elif .hook_event_name == "Interrupt" then true else ask == $a.ask and [.agent_id, .tool_name] == $a.by end' >/dev/null 2>&1 && rm -f "$ask"
  # a turn that ends with a question waits for an answer though herdr calls it done: keep the question for its card
  if printf '%s' "$in" | jq -e '.hook_event_name == "Stop" and .agent_id == null' >/dev/null 2>&1; then
    said=$(tail -c 400000 "$(printf '%s' "$in" | jq -r '.transcript_path // empty')" 2>/dev/null | grep '"type":"assistant"' | tail -1 |
      jq -c --arg pane "$HERDR_PANE_ID" '[.message.content[]? | select(.type == "text") | .text] | join("\n") | split("\n")
        | map(select(test("\\S"))) | last // "" | gsub("^[#>*\\s-]+|\\*+"; "") | select(test("[?？]\\s*$")) | {$pane, said: .}' 2>/dev/null)
    if [ -n "$said" ]; then printf '%s\n' "$said" | put "$state/said-$HERDR_PANE_ID"; else rm -f "$state/said-$HERDR_PANE_ID"; fi
  fi
  # the main agent's tool or turn ended; a subagent's tool, or one that ran beside the tool in the row, leaves the
  # row alone. It only shows from a minute on, so most tools have nothing to clear.
  [ -f "$run" ] && printf '%s' "$in" | jq -e --arg id "$(head -1 "$run")" '.agent_id == null and (.tool_use_id // $id) == $id' >/dev/null 2>&1 || exit 0
  began=$(stat -f %m "$run"); rm -f "$run"
  [ $(( $(date +%s) - began )) -lt 60 ] || publish "card_activity="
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
    # in the colours of the cards: the step in plum, done steps grey, the current one bold brown. A list longer than
    # the pane folds the done steps before the current one into a line
    rows=$(stty size 2>/dev/null | cut -d' ' -f1)
    printf '%s\n' "$list" | awk -v e="$e" -v room=$(( ${rows:-40} - 7 )) -v total="$(printf '%s\n' "$list" | wc -l)" '
      function fold() { if (done) { print "  " e "[38;2;107;97;82m✓ " done " steps done" e "[0m"; used++; done = 0 } }
      NR == 1 { print "  " e "[38;2;125;70;114m" $0 e "[0m\n"; next }
      /^✓/ && total - 1 > room && !seen { done++; next }
      { fold() }
      # past the room, the rest is a count
      cut || used >= room - 1 && used + total - NR + 1 > room { cut = 1; left++; next }
      /^✓/ { print "  " e "[38;2;107;97;82m" $0 e "[0m"; used++; next }
      /^▸/ { seen = 1; print "  " e "[1;38;2;127;68;16m" $0 e "[0m"; used++; next }
      { seen = 1; print "  " $0; used++ }
      END { fold(); if (left) print "  ○ " left " more" }'
  else
    echo "  이 세션에는 todo list가 없습니다."
  fi
  printf '\n  %s[2m아무 키나 누르면 닫힙니다%s[0m' "$e" "$e"
  stty raw -echo 2>/dev/null; dd bs=1 count=1 >/dev/null 2>&1; stty sane 2>/dev/null
  ;;
wt-popup)
  # every linked worktree of the workspace in focus: what "+9 more" in Spaces stands for
  IFS='
'
  ws=${HERDR_ACTIVE_WORKSPACE_ID:-$(herdr api snapshot 2>/dev/null | jq -r '.result.snapshot.focused_workspace_id // empty')}
  rows=$(wt_rows "$(herdr worktree list --workspace "$ws" 2>/dev/null)" "$(busy_dirs "$(herdr pane list 2>/dev/null)")")
  e=$(printf '\033')
  printf '\n  %s[1m%s%s[0m  worktree %s개\n\n' "$e" "$(herdr workspace get "$ws" 2>/dev/null | jq -r '.result.workspace.label // empty')" "$e" "$(printf '%s' "$rows" | grep -c .)"
  # in the colours of Spaces
  printf '%s\n' "$rows" | awk -v e="$e" '/^●/ { print "  " e "[38;2;127;68;16m" $0 e "[0m" } /^✓/ { print "  " e "[38;2;63;92;32m" $0 e "[0m" } /^○/ { print "  " $0 }'
  printf '\n  %s[2m● 사용 중   ✓ 병합됨   ○ 병합 전\n  아무 키나 누르면 닫힙니다%s[0m' "$e" "$e"
  stty raw -echo 2>/dev/null; dd bs=1 count=1 >/dev/null 2>&1; stty sane 2>/dev/null
  ;;
cards)
  snapshot=$(herdr api snapshot 2>/dev/null) || exit 0
  set -f # a title may hold a "*"
  # shellcheck disable=SC2046
  { printf '%s\n' "$snapshot"
    # when each Claude at rest was last used: the last write to its transcript, which a restart of herdr leaves alone
    for p in $(printf '%s' "$snapshot" | jq -r '.result.snapshot.agents[] | select(.agent == "claude" and .agent_status == "idle").pane_id'); do
      t=""; read -r t 2>/dev/null < "$state/transcript-$p"
      [ -n "$t" ] && u=$(stat -f %m "$t" 2>/dev/null) && printf '{"pane":"%s","used":%s}\n' "$p" "$u"
    done; } |
    jq -cs '{snapshot: .[0].result.snapshot, facts: (reduce .[1:][] as $f ({}; .[$f.pane] += $f))}' - $(ls "$state" | sed -En "s#^(facts|ask|said)-#$state/&#p") |
    jq -L "$here" -rf "$here/cards.jq" > "$state/cards.$$"
  # the turning titles first: a card that has just stopped must not get one more frame over the title it gets here
  sed -n 's/^spin	[^	]*	//p' "$state/cards.$$" > "$state/spin.$$" && mv "$state/spin.$$" "$state/spin"
  grep -v '^spin	' "$state/cards.$$" |
    { rm -f "$state/cards.$$"
    while IFS= read -r line; do
      IFS='	'
      # shellcheck disable=SC2086
      set -- $line
      IFS=' '
      kind=$1 id=$2; shift 2
      [ "$kind" = tab ] && { herdr tab rename "$id" "$1" >/dev/null 2>&1; continue; }
      # herdr-agent-inbox's Inbox view sorts agents by rank across workspaces and re-sets it on every reconnect,
      # so set a view in the order of the groups, on every run: card_pos, each card's place as cards.jq counts it,
      # so prefix+shift+N goes to the N-th card from the top. Its label is the totals.
      [ "$kind" = view ] && {
        jq -cn --arg label "$id" '{id: "card:view", method: "agent.view.set", params: {source: "user:card", $label,
          sort: [{field: {token: "card_pos"}, order: "asc"}, {field: "state_change_seq", order: "desc"}]}}' |
          nc -U -w 2 "${HERDR_SOCKET_PATH:-$HOME/.config/herdr/herdr.sock}" >/dev/null 2>&1
        continue
      }
      n=$#
      while [ "$n" -gt 0 ]; do
        case "$1" in display_agent=*) set -- "$@" --display-agent "${1#*=}" ;; *) set -- "$@" --token "$1" ;; esac
        shift; n=$((n - 1))
      done
      # kind: pane or workspace
      herdr "$kind" report-metadata "$id" --source user:card "$@" >/dev/null 2>&1
    done; }
  ;;
started)
  # herdr's server started: nothing that is there again has just finished (see phone)
  rm -f "$state"/worked-* "$state"/alerted-*
  sh "$here/card.sh" cards; sh "$here/card.sh" worktrees
  spin_up
  # herdr brings the board's tab back with a plain shell in it, which needs a moment to start
  sleep 3; sh "$here/card.sh" board again
  ;;
spin)
  # the turning mark of the working cards, and of their count in Spaces: cards.jq leaves in $state/spin the request that
  # sets each title or count, with @F@ where the mark goes, and this sends it with the next frame every 0.4 s, straight to the socket, as
  # one request per connection is all herdr reads. One at a time: a newer one takes over; it ends with the server.
  echo $$ > "$state/spin.pid"
  sock=${HERDR_SOCKET_PATH:-$HOME/.config/herdr/herdr.sock} fails=0
  while [ $fails -lt 20 ]; do
    for f in ⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏; do
      read -r pid < "$state/spin.pid" && [ "$pid" = $$ ] && [ -S "$sock" ] || exit 0
      [ -s "$state/spin" ] || { sleep 1; continue; }
      while IFS= read -r req; do
        if printf '%s\n' "${req%%@F@*}$f${req#*@F@}" | nc -U -w 1 "$sock" >/dev/null 2>&1; then fails=0; else fails=$((fails + 1)); fi
      done < "$state/spin" 2>/dev/null
      sleep 0.4
    done
  done
  ;;
changed)
  # a question is over once the agent is no longer blocked; one left behind would show again, in red, the next time
  # herdr sees a dialog no hook reports. The 10 s spare a question whose hook came just before herdr saw it.
  p=$(printf '%s' "$HERDR_PLUGIN_EVENT_JSON" | jq -r 'select(.data.agent_status != "blocked") | .data.pane_id // empty' 2>/dev/null)
  [ -n "$p" ] && [ -f "$state/ask-$p" ] && [ $(( $(date +%s) - $(stat -f %m "$state/ask-$p") )) -ge 10 ] && rm -f "$state/ask-$p"
  # one command per event: herdr runs 32 plugin commands at once and drops the rest. The phone first, because it
  # has to see every state.
  sh "$here/card.sh" phone; sh "$here/card.sh" alert; sh "$here/card.sh" cards; sh "$here/card.sh" worktrees --throttle
  # herdr-agent-inbox ranks the agent anew 0.4 s after the change, and the group heads follow its rank
  (sleep 1; sh "$here/card.sh" cards) >/dev/null 2>&1 &
  ;;
worktrees)
  # the linked worktrees of each workspace's repo, but those open as a workspace of their own, in Spaces rows:
  #   ● in use: a pane's cwd, a Claude session or its running subagent is inside it
  #   ✓ merged: its branch has a commit of its own and is in the main checkout's HEAD or origin/HEAD
  #   ○ neither
  # Those in use by name in card_wt_1..4; the rest counted in card_wt_more ("+5 more · ✓1 · ctrl+b /", the key that lists them all), or named when it is one.
  # More rows would push the other workspaces off the panel.
  stamp="$state/worktrees.stamp"
  [ "$2" = --throttle ] && [ -f "$stamp" ] && [ $(( $(date +%s) - $(stat -f %m "$stamp") )) -lt 60 ] && exit 0
  : > "$stamp"
  IFS='
'
  panes=$(herdr pane list 2>/dev/null) && [ -n "$panes" ] || exit 0 # keep the last good rows
  busy=$(busy_dirs "$panes")
  for ws in $(herdr workspace list 2>/dev/null | jq -r '.result.workspaces[] | .workspace_id + (if .worktree.is_linked_worktree then "-" else "" end)'); do
    list=$(herdr worktree list --workspace "${ws%-}" 2>/dev/null)
    # a workspace opened in a linked worktree sits under its repo's workspace, which lists the worktrees already;
    # with the repo's own workspace not open, it lists them itself
    case "$ws" in *-) ws=${ws%-}
      if printf '%s' "$list" | jq -e '[.result.worktrees[]? | select(.is_linked_worktree | not) | .open_workspace_id] | any(. != null)' >/dev/null 2>&1; then
        herdr workspace report-metadata "$ws" --source user:card --token card_wt_1= --token card_wt_2= \
          --token card_wt_3= --token card_wt_4= --token card_wt_more= >/dev/null 2>&1; continue
      fi ;; esac
    rows=$(wt_rows "$list" "$busy")
    used=$(printf '%s\n' "$rows" | grep '^●' | head -4)
    rest=$(printf '%s\n' "$rows" | grep . | grep -vxF -e "$used")
    set --
    k=1
    while [ $k -le 4 ]; do set -- "$@" --token "card_wt_$k=$(printf '%s\n' "$used" | sed -n "${k}p")"; k=$((k + 1)); done
    n=$(printf '%s' "$rest" | grep -c .) merged=$(printf '%s' "$rest" | grep -c '^✓')
    case $n in 0) more="" ;; 1) more=$rest ;; *) more="+$n more"; [ "$merged" -gt 0 ] && more="$more · ✓$merged"; more="$more · ctrl+b /" ;; esac
    herdr workspace report-metadata "$ws" --source user:card "$@" --token "card_wt_more=$more" >/dev/null 2>&1
  done
  ;;
mac-space)
  # the workspace that shows this Mac's usage, made once and put first. One that is there already is only moved
  ws=$(herdr workspace list 2>/dev/null | jq -r 'first(.result.workspaces[] | select(.label == "mac") | .workspace_id) // empty')
  [ -n "$ws" ] || ws=$(herdr workspace create --label mac --cwd "$HOME" --no-focus | jq -r '.result.workspace.workspace_id // empty')
  [ -n "$ws" ] || exit 1
  jq -cn --arg ws "$ws" '{id: "card:mac", method: "workspace.move", params: {workspace_id: $ws, insert_index: 0}}' |
    nc -U -w 2 "${HERDR_SOCKET_PATH:-$HOME/.config/herdr/herdr.sock}"
  sh "$here/card.sh" cards; sh "$here/card.sh" usage; sh "$here/card.sh" board
  ;;
board)
  # it types only into the shell of the tab "board": not where a program or an agent runs
  ws=$(herdr workspace list 2>/dev/null | jq -r 'first(.result.workspaces[] | select(.label == "mac") | .workspace_id) // empty')
  [ -n "$ws" ] || exit 1
  tab=$(herdr tab list --workspace "$ws" 2>/dev/null | jq -r 'first(.result.tabs[] | select(.label == "board") | .tab_id) // empty')
  if [ -n "$tab" ]; then
    pane=$(herdr pane list 2>/dev/null | jq -r --arg t "$tab" 'first(.result.panes[] | select(.tab_id == $t and .agent == null) | .pane_id) // empty')
    [ -n "$pane" ] && herdr pane process-info --pane "$pane" 2>/dev/null |
      jq -e '.result.process_info | .shell_pid == .foreground_process_group_id' >/dev/null || exit 0
  else
    [ "$2" = again ] && exit 0
    pane=$(herdr tab create --workspace "$ws" --cwd "$HOME" --label board --no-focus | jq -r '.result.root_pane.pane_id // empty')
    [ -n "$pane" ] || exit 1
    sleep 1
  fi
  herdr pane run "$pane" "python3 ~/.config/herdr/card/board.py" >/dev/null
  ;;
usage)
  # this Mac's usage, with a line under it, on top of the Spaces panel: herdr has no panel of
  # its own for it, so it is a workspace of its own, "mac" (card.sh mac-space).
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
  elif [ $disk_lv = crit ] && [ ! -f "$state/disk-low" ]; then : > "$state/disk-low"; herdr notification show "Disk low" --body "${disk}G free" >/dev/null 2>&1; fi
  # the icons are in the Nerd Font that Ghostty brings along: a chip, a memory bar, a disk. They draw wider than a column
  cpu_i=$(printf '\357\222\274') mem_i=$(printf '\363\260\215\233') disk_i=$(printf '\363\260\213\212')
  IFS='
'
  row=$(level_tokens cpu $cpu_lv "$cpu_i  $cpu%"; level_tokens mem $mem_lv "$mem_i  $mem%"; level_tokens disk $disk_lv "$disk_i  ${disk}G"
    echo "card_rule=───────────────────────────────")
  # they expire after 30 s, so the numbers of a stopped updater disappear
  ws=$(herdr workspace list 2>/dev/null | jq -r 'first(.result.workspaces[] | select(.label == "mac") | .workspace_id) // empty')
  set --
  for t in $row; do set -- "$@" --token "$t"; done
  [ -n "$ws" ] && herdr workspace report-metadata "$ws" --source user:card --ttl-ms 30000 "$@" >/dev/null 2>&1
  # the turning mark, again if it stopped
  spin_up
  # with every agent idle nothing else refreshes the branch and worktree rows, or the mark of a finished agent
  # that somebody has looked at
  sh "$here/card.sh" worktrees --throttle
  sh "$here/card.sh" cards
  ;;
codex-session)
  # ponytail: Codex reports only at SessionStart, so a branch switched later shows on the next session
  [ -z "$CLAUDECODE" ] || exit 0 # codex exec run by Claude: the card is Claude's
  dir=$(jq -r '.cwd // empty')
  cfg="$HOME/.codex/config.toml"
  model=$(sed -n 's/^model *= *"\(.*\)"/\1/p' "$cfg" | head -1)
  effort=$(sed -n 's/^model_reasoning_effort *= *"\(.*\)"/\1/p' "$cfg" | head -1)
  IFS='
'
  # shellcheck disable=SC2046
  [ -n "$HERDR_PANE_ID" ] && facts "$(branch "${dir:-$PWD}")" "${model:-codex}" "$effort" ""
  # no context: it is not known yet, and nothing reports it later. Clear the rows of a Claude that was here before.
  # shellcheck disable=SC2046
  publish $(level_tokens ctx) "card_activity="
  ;;
phone-setup)
  url=$(printf '%s' "$2" | sed -En 's#^(https://[^/]+/[A-Za-z0-9_-]+).*#\1#p')
  [ -n "$url" ] || { echo "usage: card.sh phone-setup https://api.day.app/<key>   (the address the Bark app shows)"; exit 1; }
  (umask 077; printf '%s\n%s\n' "$url" "$(openssl rand -hex 16)" > "$phone")
  printf '\n  Bark 앱의 Encryption Settings에 아래처럼 넣고 Done을 눌러 주세요.\n\n  Algorithm  AES256\n  Mode       CBC\n  Padding    pkcs7\n  Key        %s\n\n  IV 칸이 있는 예전 버전이라면 0을 16개 넣으면 됩니다.\n\n  저장한 뒤 Enter를 누르면 시험 알림을 보냅니다. ' "$(sed -n 2p "$phone")"
  read -r _
  push herdr "휴대폰이 연결됐습니다" setup && echo "  보냈습니다. 휴대폰을 확인해 주세요."
  ;;
phone)
  [ -f "$phone" ] || exit 0
  pane=$(printf '%s' "$HERDR_PLUGIN_EVENT_JSON" | jq -r .data.pane_id)
  worked="$state/worked-$pane"
  # one alert per stretch of work: only the first stop after "working" gets to remove the marker. herdr
  # sends this event for mere title changes too, and "idle" again once somebody looks at a "done" pane.
  case "$(printf '%s' "$HERDR_PLUGIN_EVENT_JSON" | jq -r .data.agent_status)" in
    working) : > "$worked"; exit 0 ;;
    idle | done | blocked) ;;
    *) exit 0 ;;
  esac
  rm "$worked" 2>/dev/null || exit 0
  stopped=$(date +%s)
  agent=$(herdr agent get "$pane" 2>/dev/null)
  # herdr runs these events in parallel: the agent may be at work again by now, and its next stop needs the marker
  [ "$(printf '%s' "$agent" | jq -r .result.agent.agent_status)" = working ] && { : > "$worked"; exit 0; }
  seq=$(printf '%s' "$agent" | jq -r .result.agent.state_change_seq)
  [ -n "$seq" ] || exit 0
  # in the background: herdr runs at most 32 plugin commands at once, and this waits until the terminals
  # have been untouched for 3 minutes. Input more than a minute after the stop means somebody stayed and
  # herdr's own alert did the job; sooner, they may be on their way out. An agent that moved on needs no alert.
  (
    while sleep 10; do
      agent=$(herdr agent get "$pane" 2>/dev/null)
      [ "$(printf '%s' "$agent" | jq -r .result.agent.state_change_seq)" = "$seq" ] || exit 0
      last=$(last_input)
      [ "$last" -gt $((stopped + 60)) ] && exit 0
      [ $(( $(date +%s) - last )) -ge 180 ] && break
    done
    # what it is by now, not what the event said
    text=$(say "$agent" "$pane" "
")
    push "$(printf '%s' "$agent" | jq -r '.result.agent.terminal_title_stripped // "herdr"')" "$text" "$pane-$seq" || date '+%F %T no alert sent' >> "$state/phone-failed"
  ) >/dev/null 2>&1 &
  ;;
alert)
  # a line "<epoch> TAB <pane> TAB <title> TAB <words>" in $state/alerts, which a computer attached over ssh follows (remote-fonts.sh's
  # mini) to show a notification that opens the agent when clicked: when an agent stops or waits after working, if
  # a second later it still does and its pane is not the one in focus, as herdr decides for its own toast
  pane=$(printf '%s' "$HERDR_PLUGIN_EVENT_JSON" | jq -r .data.pane_id)
  m="$state/alerted-$pane"
  case "$(printf '%s' "$HERDR_PLUGIN_EVENT_JSON" | jq -r .data.agent_status)" in
    working) : > "$m"; exit 0 ;;
    idle | done | blocked) ;;
    *) exit 0 ;;
  esac
  rm "$m" 2>/dev/null || exit 0
  (
    sleep 1
    agent=$(herdr agent get "$pane" 2>/dev/null)
    case "$(printf '%s' "$agent" | jq -r '.result.agent | "\(.agent_status) \(.focused)"')" in
      working*) : > "$m"; exit 0 ;;
      *" true" | "" | "null null") exit 0 ;;
    esac
    printf '%s' "$agent" | jq -r --arg words "$(say "$agent" "$pane" " · ")" --arg now "$(date +%s)" '.result.agent
      | [$now, .pane_id, (.terminal_title_stripped // "herdr"), $words] | map(gsub("[\t\r\n]"; " ")) | join("\t")' >> "$state/alerts"
    # a follower reads only what comes after it started and skips a line it has seen, so the file need not grow
    [ "$(wc -c < "$state/alerts")" -lt 100000 ] || tail -n 50 "$state/alerts" | put "$state/alerts"
  ) >/dev/null 2>&1 &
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
