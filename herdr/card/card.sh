#!/bin/sh
# Fills the herdr sidebar card for the agent in this pane, and the quota summary in the tab bar.
#   card.sh claude-statusline   statusLine command: publish, then run the user's own statusline
#   card.sh subagent start|stop|reset   Claude hooks: count running subagents (shown as "bg N")
#   card.sh codex-session       Codex SessionStart hook: model and effort from ~/.codex/config.toml
#   card.sh tabbar              tab_bar_right command: account quota per provider
state="$HOME/.local/state/herdr-card"
mkdir -p "$state"

# meter <used percent> -> "▰▰▰▱▱▱▱▱▱▱ 27%"
meter() {
  n=$(( ($1 + 5) / 10 )); [ "$n" -gt 10 ] && n=10
  bar=""; i=0
  while [ $i -lt 10 ]; do
    if [ $i -lt "$n" ]; then bar="${bar}▰"; else bar="${bar}▱"; fi
    i=$((i + 1))
  done
  printf '%s %3s%%' "$bar" "$1"
}

# level <used percent> -> n | hi | crit (same thresholds as the mockup)
level() {
  if [ "$1" -ge 90 ]; then echo crit; elif [ "$1" -ge 75 ]; then echo hi; else echo n; fi
}

# publish k=v ... for this pane; empty values clear a token
publish() {
  [ -n "$HERDR_PANE_ID" ] || return 0
  set -- "$@" "card_pane=${HERDR_PANE_ID#*:}" "card_sep=──────────────────────"
  n=$#
  while [ "$n" -gt 0 ]; do set -- "$@" --token "$1"; shift; n=$((n - 1)); done
  herdr pane report-metadata "$HERDR_PANE_ID" --source user:card "$@" >/dev/null 2>&1
}

# ctx tokens: exactly one of card_ctx_n / _hi / _crit carries the meter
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
      IFS='
'
      # shellcheck disable=SC2046
      publish "card_model=Claude/$model" "card_effort=$effort" $(ctx_tokens "$ctx") "$(bg_token)"
    ) &
  fi
  printf '%s' "$input" | sh "$HOME/.claude/statusline-command.sh"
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
codex-session)
  cat >/dev/null
  cfg="$HOME/.codex/config.toml"
  model=$(sed -n 's/^model *= *"\(.*\)"/\1/p' "$cfg" | head -1)
  effort=$(sed -n 's/^model_reasoning_effort *= *"\(.*\)"/\1/p' "$cfg" | head -1)
  ctx=$(jq -r '.context.used_percent // 0 | floor' "$HOME/.local/state/herdr/plugins/herdr-agent-usage/codex-app-server.json" 2>/dev/null || echo 0)
  IFS='
'
  # shellcheck disable=SC2046
  publish "card_model=Codex/${model:-codex}" "card_effort=$effort" $(ctx_tokens "$ctx")
  ;;
tabbar)
  # one line; herdr strips colour, so the level is spelled with a mark: ! from 75%, !! from 90%
  mark() { case $(level "$1") in crit) echo '!!' ;; hi) echo '!' ;; esac; }
  out=""
  cq="$state/claude-quota.json"
  if [ -f "$cq" ]; then
    five=$(jq -r '.five.used_percentage // empty | floor' "$cq"); week=$(jq -r '.week.used_percentage // empty | floor' "$cq")
    out="Claude"
    [ -n "$five" ] && out="$out 5h $five%$(mark "$five")"
    [ -n "$week" ] && out="$out 7d $week%$(mark "$week")"
  fi
  xq="$HOME/.local/state/herdr/plugins/herdr-agent-usage/codex-app-server.json"
  if [ -f "$xq" ]; then
    five=$(jq -r '[.windows[] | select(.kind == "five_hour" or .kind == "5h")][0].used_percent // empty | floor' "$xq")
    week=$(jq -r '[.windows[] | select(.kind == "weekly")][0].used_percent // empty | floor' "$xq")
    x="Codex"
    [ -n "$five" ] && x="$x 5h $five%$(mark "$five")"
    [ -n "$week" ] && x="$x 7d $week%$(mark "$week")"
    out="${out:+$out │ }$x"
  fi
  echo "$out"
  ;;
esac
