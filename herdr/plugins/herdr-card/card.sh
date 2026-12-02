#!/bin/sh
# herdr-card: the parts of the agent card herdr and other plugins can't see.
# Claude and Codex know their model, effort, context, running subagents and the command awaiting
# approval; this script reports them as pane metadata ($card_* tokens) and prints account quota for
# the tab bar. Titles, ages, settle and state counts come from herdr-agent-inbox; brand icons and
# Codex quota from herdr-agent-usage.
#
#   card.sh claude-statusline        Claude statusLine: report, then run the statusline it replaced
#   card.sh subagent start|stop|reset   Claude SubagentStart / SubagentStop / SessionStart hooks
#   card.sh tool | notify | activity    Claude PreToolUse / Notification / PostToolUse+Stop hooks
#   card.sh codex-session            Codex SessionStart hook
#   card.sh quota [--throttle]       account quota for the Spaces panel (statusline, plugin events)
#   card.sh configure | uninstall    plugin actions: add or remove the Claude and Codex hooks
here=$(cd "$(dirname "$0")" && pwd)
state="$HOME/.local/state/herdr-card"
mkdir -p "$state"
usage_state="$HOME/.local/state/herdr/plugins/herdr-agent-usage"

# meter <used percent> -> "▰▱▱▱▱ 27%" (5 cells: "blocked · bg 2 · ctx ▰▰▰▰▰ 100%" fits 31 columns)
meter() {
  n=$(( ($1 * 5 + 50) / 100 )); [ "$n" -gt 5 ] && n=5
  bar=""; i=0
  while [ $i -lt 5 ]; do
    if [ $i -lt "$n" ]; then bar="${bar}▰"; else bar="${bar}▱"; fi
    i=$((i + 1))
  done
  printf '%s %s%%' "$bar" "$1"
}

# level <used percent> -> n | hi (75%+) | crit (90%+)
level() {
  if [ "$1" -ge 90 ]; then echo crit; elif [ "$1" -ge 75 ]; then echo hi; else echo n; fi
}

# publish k=v ... for this pane; an empty value clears the token
publish() {
  [ -n "$HERDR_PANE_ID" ] || return 0
  set -- "$@" "card_sep=───────────────────────────────"
  n=$#
  while [ "$n" -gt 0 ]; do set -- "$@" --token "$1"; shift; n=$((n - 1)); done
  herdr pane report-metadata "$HERDR_PANE_ID" --source user:card "$@" >/dev/null 2>&1
}

# exactly one of card_ctx_n / _hi / _crit carries the meter, so each level gets its own colour
ctx_tokens() {
  lv=$(level "$1"); m="ctx $(meter "$1")"
  for l in n hi crit; do
    if [ "$l" = "$lv" ]; then printf 'card_ctx_%s=%s\n' "$l" "$m"; else printf 'card_ctx_%s=\n' "$l"; fi
  done
}

bg_token() {
  c=$(cat "$state/bg-$HERDR_PANE_ID" 2>/dev/null || echo 0)
  if [ "$c" -gt 0 ]; then echo "card_bg=bg $c"; else echo "card_bg="; fi
}

# resets_in <epoch> -> 2h11m | 4d3h
resets_in() {
  d=$(( $1 - $(date +%s) )); [ "$d" -lt 0 ] && d=0
  if [ "$d" -ge 86400 ]; then echo "$((d / 86400))d$((d % 86400 / 3600))h"; else echo "$((d / 3600))h$((d % 3600 / 60))m"; fi
}

# hooks <file> <event> <arg> ... : the card hook entries configure adds
CARD_CMD="sh $here/card.sh"
claude_hooks='SubagentStart:subagent start|SubagentStop:subagent stop|SessionStart:subagent reset|PreToolUse:tool|Notification:notify|PostToolUse:activity|Stop:activity'

strip_card_hooks() {  # drop every hook entry that runs card.sh
  jq '(.hooks // {}) |= with_entries(.value |= map(select(([.hooks[]?.command] | map(test("card\\.sh")) | any) | not)) | select(.value | length > 0))' "$1"
}

case "$1" in
claude-statusline)
  input=$(cat)
  printf '%s' "$input" | jq -c '{at: now, five: .rate_limits.five_hour, week: .rate_limits.seven_day}' \
    > "$state/claude-quota.json" 2>/dev/null
  if [ -n "$HERDR_PANE_ID" ]; then
    model=$(printf '%s' "$input" | jq -r '.model.display_name // empty')
    effort=$(printf '%s' "$input" | jq -r '.effort.level // empty')
    ctx=$(printf '%s' "$input" | jq -r '.context_window.used_percentage // 0 | floor')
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
      tab=$(herdr pane get "$HERDR_PANE_ID" 2>/dev/null | jq -r '.result.pane.tab_id')
      tab=$(herdr tab list 2>/dev/null | jq -r --arg t "$tab" '.result.tabs[] | select(.tab_id == $t) | .label')
      publish "card_icon=$(printf '\356\206\240')" "card_tab=${tab:+tab $tab}" "card_model=Claude/$model" "card_effort=$effort" $(ctx_tokens "$ctx") "$(bg_token)" "card_quota=$alarm"
      sh "$here/card.sh" quota --throttle
    ) &
  fi
  next=$(cat "$state/next-statusline" 2>/dev/null)
  [ -n "$next" ] && printf '%s' "$input" | sh -c "$next"
  ;;
subagent)
  [ -n "$HERDR_PANE_ID" ] || exit 0
  cat >/dev/null
  f="$state/bg-$HERDR_PANE_ID"
  c=$(cat "$f" 2>/dev/null || echo 0)
  case "$2" in
    start) c=$((c + 1)) ;;
    stop) c=$((c - 1)); [ "$c" -lt 0 ] && c=0 ;;
    reset) c=0 ;;
  esac
  echo "$c" > "$f"
  publish "$(bg_token)"
  ;;
tool)
  # remember what is about to run, in case it stops for approval
  [ -n "$HERDR_PANE_ID" ] || exit 0
  jq -r '"$ " + (.tool_input.command // .tool_input.file_path // .tool_input.url // .tool_name) | gsub("\\s+"; " ") | if length > 30 then .[0:29] + "…" else . end' \
    > "$state/cmd-$HERDR_PANE_ID" 2>/dev/null
  ;;
notify)
  # show the remembered command only while it waits for approval
  [ -n "$HERDR_PANE_ID" ] || exit 0
  kind=$(jq -r '.notification_type // (if (.message // "" | test("permission"; "i")) then "permission_prompt" else "" end)')
  [ "$kind" = permission_prompt ] && publish "card_cmd=$(cat "$state/cmd-$HERDR_PANE_ID" 2>/dev/null)"
  ;;
activity)
  [ -n "$HERDR_PANE_ID" ] || exit 0
  cat >/dev/null
  publish "card_cmd="
  ;;
codex-session)
  cat >/dev/null
  cfg="$HOME/.codex/config.toml"
  model=$(sed -n 's/^model *= *"\(.*\)"/\1/p' "$cfg" | head -1)
  effort=$(sed -n 's/^model_reasoning_effort *= *"\(.*\)"/\1/p' "$cfg" | head -1)
  ctx=$(jq -r '.context.used_percent // 0 | floor' "$usage_state/codex-app-server.json" 2>/dev/null || echo 0)
  IFS='
'
  # shellcheck disable=SC2046
  publish "card_icon=$(printf '\356\206\241')" "card_model=Codex/${model:-codex}" "card_effort=$effort" $(ctx_tokens "$ctx")
  ;;
quota)
  # account quota as workspace metadata, drawn in the Spaces panel like the mockup's footer:
  #   card_q_<provider>_icon, card_q_<provider>_name ("~" when older than 30 min)
  #   card_q_<provider>_<5h|7d>_<n|hi|crit> = "5h ▰▰▰▱▱ 63% ↻2h11m"; one level carries it, "5h ?" when unreported
  stamp="$state/quota.stamp"
  [ "$2" = --throttle ] && [ -f "$stamp" ] && [ $(( $(date +%s) - $(stat -f %m "$stamp") )) -lt 20 ] && exit 0
  : > "$stamp"
  set --  # tokens accumulate in "$@"
  window_tokens() {  # window_tokens <prefix> <label> <used> <resets_at>
    lv=n; v="$2 ?"
    if [ -n "$3" ]; then lv=$(level "$3"); v="$2 $(meter "$3")${4:+ ↻$(resets_in "$4")}"; fi
    for l in n hi crit; do
      if [ "$l" = "$lv" ]; then printf '%s_%s=%s\n' "$1" "$l" "$v"; else printf '%s_%s=\n' "$1" "$l"; fi
    done
  }
  IFS='
'
  cq="$state/claude-quota.json"
  if [ -f "$cq" ]; then
    stale=""; [ $(( $(date +%s) - $(jq -r '.at | floor' "$cq") )) -gt 1800 ] && stale=" ~"
    set -- "$@" "card_q_claude_icon=$(printf '\356\206\240')" "card_q_claude_name=Claude$stale" \
      $(window_tokens card_q_claude_5h 5h "$(jq -r '.five.used_percentage // empty | floor' "$cq")" "$(jq -r '.five.resets_at // empty' "$cq")") \
      $(window_tokens card_q_claude_7d 7d "$(jq -r '.week.used_percentage // empty | floor' "$cq")" "$(jq -r '.week.resets_at // empty' "$cq")")
  fi
  xq="$usage_state/codex-app-server.json"
  if [ -f "$xq" ]; then
    stale=""; [ $(( $(date +%s) - $(stat -f %m "$xq") )) -gt 1800 ] && stale=" ~"
    w() { jq -r "[.windows[] | select(.kind == \"$1\")][0].$2 // empty | if type == \"number\" then floor else . end" "$xq"; }
    set -- "$@" "card_q_codex_icon=$(printf '\356\206\241')" "card_q_codex_name=Codex$stale" \
      $(window_tokens card_q_codex_5h 5h "$(w five_hour used_percent)" "$(w five_hour resets_at)") \
      $(window_tokens card_q_codex_7d 7d "$(w weekly used_percent)" "$(w weekly resets_at)")
  fi
  n=$#
  while [ "$n" -gt 0 ]; do set -- "$@" --token "$1"; shift; n=$((n - 1)); done
  for ws in $(herdr workspace list 2>/dev/null | jq -r '.result.workspaces[].workspace_id'); do
    herdr workspace report-metadata "$ws" --source user:card "$@" >/dev/null 2>&1
  done
  ;;
configure)
  s="$HOME/.claude/settings.json"; x="$HOME/.codex/hooks.json"
  cp "$s" "$state/claude-settings.before-configure.json"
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
  printf '%s\n' "$hooks" > "$s.tmp" && mv "$s.tmp" "$s"
  if [ -f "$x" ]; then
    cp "$x" "$state/codex-hooks.before-configure.json"
    strip_card_hooks "$x" | jq --arg c "$CARD_CMD codex-session || true" \
      '.hooks.SessionStart = ((.hooks.SessionStart // []) + [{"hooks": [{"type": "command", "command": $c, "timeout": 5}]}])' > "$x.tmp" && mv "$x.tmp" "$x"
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
  printf '%s\n' "$out" > "$s.tmp" && mv "$s.tmp" "$s"
  [ -f "$x" ] && strip_card_hooks "$x" > "$x.tmp" && mv "$x.tmp" "$x"
  echo "herdr-card hooks removed"
  ;;
esac
