#!/bin/sh
# remote-fonts.sh <user@host>: run on the computer you sit at, with the Mac that runs herdr as <user@host>.
# Ghostty draws with the fonts, the font map and the colours of the computer in front of you, so a MacBook
# attached over ssh needs its own copy of them. Run it again after the look has changed.
# It also adds commands to ~/.zshrc: `mini` attaches to herdr there, and again when the link was lost; `minipaste`
# sends the image on the clipboard there; and, with terminal-notifier installed, `mini` shows herdr's alerts as
# notifications that open their agent when clicked, in place of Ghostty's own, which can only bring Ghostty forward.
case "$1" in "" | *[!A-Za-z0-9@._-]*) echo "usage: sh remote-fonts.sh <user@host>"; exit 1 ;; esac
c="${GHOSTTY_CONFIG:-$HOME/Library/Application Support/com.mitchellh.ghostty/config.ghostty}"
look=$(ssh "$1" 'grep "^font-codepoint-map" ~/dotfiles/ghostty/config.ghostty; sed -n "/^# BEGIN look/,/^# END look/p" ~/dotfiles/ghostty/config.ghostty') && [ -n "$look" ] ||
  { echo "could not read the look from $1, nothing changed"; exit 1; }
mkdir -p "$HOME/Library/Fonts" "$(dirname "$c")"
scp -q "$1:Library/Fonts/HerdrAgent*.ttf" "$1:Library/Fonts/D2Coding-Ver*.ttc" "$HOME/Library/Fonts/" ||
  { echo "could not copy the fonts from $1, the config is unchanged"; exit 1; }
# block <file> <text>: put <text> at the end, in place of what an earlier run added; the last line may lack its newline
block() {
  touch "$1" && { [ -e "$1.before-herdr" ] || cp "$1" "$1.before-herdr"; } &&
    # sed stops at a byte that is no UTF-8, and an earlier block without its end would take the rest of the file along
    [ "$(LC_ALL=C grep -c '^# BEGIN from the herdr Mac' "$1")" = "$(LC_ALL=C grep -c '^# END from the herdr Mac' "$1")" ] &&
    kept=$(LC_ALL=C sed '/^# BEGIN from the herdr Mac/,/^# END from the herdr Mac/d' "$1") &&
    printf '%s\n# BEGIN from the herdr Mac\n%s\n# END from the herdr Mac\n' "$kept" "$2" > "$1.new" &&
    cat "$1.new" > "$1" && rm "$1.new" || { echo "could not change $1, it is as it was"; exit 1; }
}
# with the alerts of mini's follower, Ghostty's own notifications for herdr would come twice
command -v terminal-notifier >/dev/null && look="$look
desktop-notifications = false"
block "$c" "$look"
# mini: ssh alone notices a lost link only after hours. It then cannot tell the terminal to leave the full screen,
# mouse reports and the keyboard mode of herdr, so mini does that (\0337 keeps the cursor where it is when there was
# no full screen to leave). 255 is ssh's own failure, anything else herdr's exit.
# minipaste: an image cannot be pasted through ssh, but Claude and Codex take the path of one.
commands() { sed "s/@HOST@/$1/" <<'X'
unalias mini minipaste 2>/dev/null
# the herdr Mac's alerts, as notifications that bring Ghostty forward and open their agent when clicked. One follower
# per computer: it follows again after a lost link while a mini runs here, and ends with the last one. It needs ssh
# to log in with a key, as mini does to attach again.
minialerts() {
  command -v terminal-notifier >/dev/null || return 0
  kill -0 "$(cat ~/.cache/herdr-alerts.pid 2>/dev/null)" 2>/dev/null && return 0
  mkdir -p ~/.cache
  setopt local_options no_monitor
  (
    seen=0
    while :; do
      ssh -o BatchMode=yes -o ServerAliveInterval=15 -o ServerAliveCountMax=3 -o ConnectTimeout=10 @HOST@ \
        'tail -n 0 -F .local/state/herdr-card/alerts' 2>/dev/null |
        while IFS='	' read -r at pane title words; do
          # a line it has shown comes again when the herdr Mac trims the file
          case "$at" in "" | *[!0-9]*) continue ;; esac
          case "$pane" in "" | *[!A-Za-z0-9:_-]*) continue ;; esac
          [ "$at" -lt "$seen" ] && continue
          [ "$at" -gt "$seen" ] && { seen=$at; shown=" "; }
          case "$shown" in *" $pane "*) continue ;; esac
          shown="$shown$pane "
          # with Ghostty in front the sidebar says it, as Ghostty keeps its own notifications back then
          lsappinfo info -only bundleid "$(lsappinfo front)" 2>/dev/null | grep -q com.mitchellh.ghostty && continue
          # terminal-notifier takes a value that starts with [ ( { a quote or - for something else, unless escaped
          case "$title" in [-\[\(\{\"\']*) title="\\$title" ;; esac
          case "$words" in [-\[\(\{\"\']*) words="\\$words" ;; esac
          terminal-notifier -title "$title" -message "$words" -group "herdr-$pane" -activate com.mitchellh.ghostty \
            -execute "ssh -o BatchMode=yes -o ConnectTimeout=10 @HOST@ \"zsh -lc 'herdr agent focus $pane'\"" >/dev/null 2>&1
        done
      pgrep -f 'zsh -lc herdr' >/dev/null || break
      sleep 5
    done
  ) &
  echo $! > ~/.cache/herdr-alerts.pid
}
mini() {
  while minialerts; ssh -t -o ServerAliveInterval=5 -o ServerAliveCountMax=3 -o ConnectTimeout=10 -o Compression=yes @HOST@ 'zsh -lc herdr'; [ $? = 255 ]; do
    printf '\0337\033[<u\033[?1000;1002;1003;1004;1006;1015;2004;2031;1049l\033[<u\033[?25h'
    echo '접속이 끊겼거나 되지 않았습니다. 3초 뒤 다시 접속합니다. 그만두려면 Ctrl+C를 누르세요.'; sleep 3
  done
}
minipaste() {
  local f=/tmp/herdr-$(date +%d%H%M%S).png
  (umask 077; osascript -e "set f to open for access POSIX file \"$f\" with write permission" -e 'write (the clipboard as «class PNGf») to f') >/dev/null 2>&1 ||
    { rm -f $f; echo '클립보드에 이미지가 없습니다.'; return 1; }
  ssh -o ConnectTimeout=10 @HOST@ "umask 077; cat > $f" < $f && printf %s $f | pbcopy && echo '보냈습니다. herdr 창에서 Cmd+V를 누르세요.'
  rm -f $f
}
X
}
block "$HOME/.zshrc" "$(commands "$1")"
echo "done: quit Ghostty with Cmd+Q and open it again (the agents keep running), then type mini to attach"
