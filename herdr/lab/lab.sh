#!/bin/sh
# lab.sh: a throwaway herdr with made-up agents, to see the sidebar without the live server.
#   sh lab.sh [cols rows]    a fresh lab with the agents of scene.tsv, attached in a detached tmux
#   sh lab.sh shot <name>    its screen as <name>.txt, and <name>.png when Google Chrome is installed
#   sh lab.sh watch          follow the lab in this terminal, read-only, and again after each fresh start
#   sh lab.sh keys <keys>    press keys in the lab, as tmux send-keys names them (C-b '#' is prefix+shift+3)
#   sh lab.sh herdr <args>   any herdr command against the lab
#   sh lab.sh stop
# The lab has its own HOME and socket under $HERDR_LAB (/tmp/herdr-lab-<uid>), so nothing reaches the live
# server, its config or ~/.claude. Needs herdr, tmux and jq; the first run installs the plugins from GitHub.
here=$(cd "$(dirname "$0")" && pwd)
lab=${HERDR_LAB:-/tmp/herdr-lab-$(id -u)}
# every HERDR_* a herdr pane hands down names the live server
for v in $(env | sed -n 's/^\(HERDR_[A-Z_]*\)=.*/\1/p'); do unset "$v"; done
unset CLAUDECODE
export HOME="$lab/home" HERDR_SOCKET_PATH="$lab/home/.config/herdr/herdr.sock" COLORTERM=truecolor
mkdir -p "$lab/shots" "$HOME/.config/herdr"
st="$HOME/.local/state/herdr-card"
t() { tmux -L herdr-lab "$@"; }

case "$1" in
herdr) shift; exec herdr "$@" ;;
keys) shift; exec tmux -L herdr-lab send-keys -t ui "$@" ;;
# a session of its own that shows the same window: tmux refuses keys sent to a session a read-only client watches
watch) while :; do { t new-session -d -t ui -s watch 2>/dev/null; t attach -r -t watch 2>/dev/null; } || { clear; echo "waiting for the lab…"; sleep 2; }; done ;;
stop) t kill-server 2>/dev/null; herdr server stop >/dev/null 2>&1; pkill -f "$lab/fake.sh" 2>/dev/null; exit 0 ;;
shot)
  out="$lab/shots/$2"
  t capture-pane -p -t ui > "$out.txt" && t capture-pane -p -e -N -t ui > "$out.ansi" || exit 1
  chrome="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
  if [ -x "$chrome" ]; then
    cols=$(t display -p -t ui '#{window_width}') rows=$(t display -p -t ui '#{window_height}')
    python3 "$here/shot.py" "$out.ansi" "$out.html" "$cols" &&
      "$chrome" --headless=new --use-mock-keychain --disable-gpu --hide-scrollbars --force-device-scale-factor=2 \
        --window-size="$((cols * 7 + 40)),$((rows * 19 + 20))" --screenshot="$out.png" "file://$out.html" >/dev/null 2>&1
  fi
  echo "$out.txt"; [ -f "$out.png" ] && echo "$out.png"
  exit 0 ;;
esac

cols=${1:-170} rows=${2:-48}
sh "$0" stop
rm -rf "$HOME/.config/herdr/session.json" "$HOME/.config/herdr/session-snapshots" "$HOME/.config/herdr/agent-inbox-state/state.json" "$st"
mkdir -p "$st"
cp "$here/../config.toml" "$HOME/.config/herdr/config.toml"
printf 'PROMPT="%%1~ %%# "\n' > "$HOME/.zshrc"
cat > "$lab/fake.sh" <<'EOF'
# stands in for an agent: the terminal title is the session title
printf '\033]2;%s\007\033[2J\033[H╭───────────────────────────────╮\n│ ✻ made-up agent for the lab   │\n╰───────────────────────────────╯\n\n> ' "$1"
while :; do sleep 3600; done
EOF

# repos: edr is behind its origin and has linked worktrees, one merged and one in use; tlr has commits to push
R="$lab/repos"
if [ ! -d "$R/edr" ]; then
  mkdir -p "$R" && cd "$R" || exit 1
  g() { git -c user.name=lab -c user.email=lab@example.com -c init.defaultBranch=main "$@" >/dev/null 2>&1; }
  for r in edr tlr notes; do g init "$r"; (cd "$r" && echo "$r" > README && g add . && g commit -m init); done
  for r in edr tlr; do g clone --bare "$r" "$r-origin"; (cd "$r" && g remote add origin "../$r-origin" && g fetch origin && g branch -u origin/main); done
  g clone edr-origin edr-up; (cd edr-up && for i in 1 2 3 4 5 6 7 8 9 10 11 12; do echo $i >> f; g add f; g commit -m "up $i"; done; g push origin main)
  (cd edr && g fetch origin)
  (cd tlr && for f in a b; do echo $f > $f; g add $f; g commit -m $f; done)
  cd edr || exit 1
  for b in feat/windivert-sni feat/block-notification-helper feat/signed-policy fix/driver-unload feat/etw-provider-rename chore/bump-wdk; do
    g worktree add -b "$b" "../edr-wt/${b#*/}"
  done
  (cd ../edr-wt/signed-policy && echo s > s && g add s && g commit -m s); g merge --no-ff -m merge feat/signed-policy
  (cd ../edr-wt/block-notification-helper && echo n > n && g add n && g commit -m n)
fi

herdr plugin list 2>/dev/null | grep -q herdr-card || {
  (herdr server > "$lab/server.log" 2>&1 &); sleep 1
  herdr plugin link "$here/../plugins/herdr-card" >/dev/null
  herdr plugin install douglascorrea/herdr-agent-inbox --yes >/dev/null
  herdr server stop >/dev/null 2>&1; sleep 1
}
ln -sfn "$here/../plugins/herdr-card" "$HOME/.config/herdr/card"
(herdr server > "$lab/server.log" 2>&1 &)
i=0; until herdr status server >/dev/null 2>&1 || [ $i -gt 50 ]; do sleep 0.1; i=$((i + 1)); done
first=$(herdr workspace list | jq -r '.result.workspaces[0].workspace_id')

# one agent per line of scene.tsv: space, folder under repos, kind, state, title, then what card.sh would have
# learnt from the session (branch, model, effort, context %, todo step, question, activity row)
spaces=""
x() { [ "$1" = - ] || printf '%s' "$1"; }
while IFS='	' read -r space dir kind state title branch model effort ctx plan ask act; do
  case "$space" in "#"* | "") continue ;; esac
  ws=$(printf '%s\n' "$spaces" | sed -n "s/^$space=//p")
  if [ -z "$ws" ]; then
    made=$(herdr workspace create --label "$space" --cwd "$R/$dir" --no-focus)
    ws=$(printf '%s' "$made" | jq -r .result.workspace.workspace_id); spaces="$spaces
$space=$ws"
  else
    made=$(herdr tab create --workspace "$ws" --cwd "$R/$dir" --no-focus)
  fi
  pane=$(printf '%s' "$made" | jq -r .result.root_pane.pane_id)
  [ "$kind" = shell ] && { focus=$(printf '%s' "$made" | jq -r .result.tab.tab_id); continue; }
  herdr pane run "$pane" "sh $lab/fake.sh '$title'" >/dev/null; sleep 0.3
  [ "$state" = idle ] || herdr pane report-agent --source lab --agent "$kind" --state working "$pane" >/dev/null
  case "$state" in idle | blocked) herdr pane report-agent --source lab --agent "$kind" --state "$state" "$pane" >/dev/null ;;
    done) sleep 0.3; herdr pane report-agent --source lab --agent "$kind" --state idle "$pane" >/dev/null ;; esac
  jq -cn --arg pane "$pane" --arg branch "$(x "$branch")" --arg model "$(x "$model")" --arg effort "$(x "$effort")" --arg plan "$(x "$plan")" \
    '{$pane, $branch, $model, $effort, $plan}' > "$st/facts-$pane"
  # the question: what a blocked agent waits on, or the one a finished agent closed its turn with
  case "$state:$ask" in *:-) ;; done:*) jq -cn --arg pane "$pane" --arg said "$ask" '{$pane, $said}' > "$st/said-$pane" ;;
    *) jq -cn --arg pane "$pane" --arg ask "$ask" '{$pane, $ask, by: [null, "Bash"], sub: false}' > "$st/ask-$pane" ;; esac
  # a row as card.sh cuts it: "│ " and the text, its tail after the last " · " kept whole
  row() { x "$1" | jq -Rr -L "$here/../plugins/herdr-card" 'include "card-text"; ltrimstr("│ ") | split(" · ")
    | if length > 1 then (.[:-1] | join(" · ")) as $h | (" · " + .[-1]) as $t | $h | line($t) else join("") | line end'; }
  set -- --token "card_activity=$(row "$act")"
  # the context meter as card.sh draws it
  [ "$ctx" = - ] || sh -c '. "$1" >/dev/null 2>&1; ctx_tokens "$2"' _ "$here/../plugins/herdr-card/card.sh" "$ctx" > "$lab/ctx"
  [ "$ctx" = - ] || while IFS= read -r kv; do set -- "$@" --token "$kv"; done < "$lab/ctx"
  herdr pane report-metadata "$pane" --source user:card "$@" >/dev/null
done < "${SCENE:-$here/scene.tsv}"

# a plain shell is focused, so no finished agent counts as seen
herdr workspace close "$first" >/dev/null 2>&1
[ -n "$focus" ] && herdr tab focus "$focus" >/dev/null 2>&1
t -f /dev/null new-session -d -s ui -x "$cols" -y "$rows" "env TERM=tmux-256color herdr"
# a window that watches must not change the size the shots are taken at
t set -g status off; t set -g escape-time 0; t set -g window-size manual
# tmux sends keys through a client of the session, and refuses when that is a read-only watcher: keep one that writes
(script -q /dev/null tmux -L herdr-lab attach -t ui >/dev/null 2>&1 &)
sleep 2
sh "$HOME/.config/herdr/card/card.sh" cards; sh "$HOME/.config/herdr/card/card.sh" worktrees
# move the line between Spaces and Agents up until the last workspace row just fits, as the README advises. herdr
# keeps it as a share of the height in client-shell/; a window that watches read-only blocks mouse keys, so write
# that share and start the client again, and drag only on a first run, before the file exists
screen=$(t capture-pane -p -t ui | cut -c1-35)
from=$(printf '%s\n' "$screen" | grep -n '^─\{30\}' | head -1 | cut -d: -f1)
last=$(printf '%s\n' "$screen" | sed -n "1,$((${from:-3} - 2))p" | grep -n '[^ ]' | tail -1 | cut -d: -f1)
to=$(( ${last:-10} + 2 ))
saved=$(ls "$HOME"/.local/state/herdr/client-shell/*.json 2>/dev/null | head -1)
if [ -n "$saved" ]; then
  printf '{\n  "sidebar_section_split": %s\n}\n' "$(awk "BEGIN { print ($to - 1) / $rows }")" > "$saved"
  t respawn-pane -k -t ui "env TERM=tmux-256color HOME='$HOME' HERDR_SOCKET_PATH='$HERDR_SOCKET_PATH' COLORTERM=truecolor herdr"
elif [ -n "$from" ]; then
  t send-keys -t ui -l "$(printf '\033[<0;10;%dM' "$from")"
  t send-keys -t ui -l "$(printf '\033[<32;10;%dM' "$to")"
  t send-keys -t ui -l "$(printf '\033[<0;10;%dm' "$to")"
fi
sleep 2
echo "lab ready: sh $0 shot <name>"
