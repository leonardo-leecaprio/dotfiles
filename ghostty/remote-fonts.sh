#!/bin/sh
# remote-fonts.sh <user@host>: run on the computer you sit at, with the Mac that runs herdr as <user@host>.
# Ghostty draws with the fonts, the font map and the colours of the computer in front of you, so a MacBook
# attached over ssh needs its own copy of them. Run it again after the look has changed.
[ -n "$1" ] || { echo "usage: sh remote-fonts.sh <user@host>"; exit 1; }
c="${GHOSTTY_CONFIG:-$HOME/Library/Application Support/com.mitchellh.ghostty/config.ghostty}"
look=$(ssh "$1" 'grep "^font-codepoint-map" ~/dotfiles/ghostty/config.ghostty; sed -n "/^# BEGIN look/,/^# END look/p" ~/dotfiles/ghostty/config.ghostty') && [ -n "$look" ] ||
  { echo "could not read the look from $1, nothing changed"; exit 1; }
mkdir -p "$HOME/Library/Fonts" "$(dirname "$c")"
scp -q "$1:Library/Fonts/HerdrAgent*.ttf" "$1:Library/Fonts/D2Coding-Ver*.ttc" "$HOME/Library/Fonts/" ||
  { echo "could not copy the fonts from $1, the config is unchanged"; exit 1; }
touch "$c"; [ -e "$c.bak" ] || cp "$c" "$c.bak"
# replace what an earlier run added; the last line may lack its newline
kept=$(sed '/^# BEGIN from the herdr Mac/,/^# END from the herdr Mac/d' "$c")
printf '%s\n# BEGIN from the herdr Mac\n%s\n# END from the herdr Mac\n' "$kept" "$look" > "$c"
echo "done: quit Ghostty with Cmd+Q and open it again (the agents keep running)"
