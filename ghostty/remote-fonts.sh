#!/bin/sh
# remote-fonts.sh <user@host>: run on the computer you sit at, with the Mac that runs herdr as <user@host>.
# Ghostty draws with the fonts, the font map and the colours of the computer in front of you, so a MacBook
# attached over ssh needs its own copy of them. Run it again after the look has changed.
# It also adds the command `mini` to ~/.zshrc: attach to herdr there, and attach again when the link was lost.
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
block "$c" "$look"
# ssh alone notices a lost link only after hours. It then cannot tell the terminal to leave the full screen,
# mouse reports and the keyboard mode of herdr, so mini does that (\0337 keeps the cursor where it is when there was
# no full screen to leave). 255 is ssh's own failure, anything else herdr's exit.
block "$HOME/.zshrc" "unalias mini 2>/dev/null
mini() {
  while ssh -t -o ServerAliveInterval=5 -o ServerAliveCountMax=3 -o ConnectTimeout=10 -o Compression=yes $1 'zsh -lc herdr'; [ \$? = 255 ]; do
    printf '\\0337\\033[<u\\033[?1000;1002;1003;1004;1006;1015;2004;2031;1049l\\033[<u\\033[?25h'
    echo '접속이 끊겼거나 되지 않았습니다. 3초 뒤 다시 접속합니다. 그만두려면 Ctrl+C를 누르세요.'; sleep 3
  done
}"
echo "done: quit Ghostty with Cmd+Q and open it again (the agents keep running), then type mini to attach"
