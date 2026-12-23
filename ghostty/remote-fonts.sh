#!/bin/sh
# remote-fonts.sh <user@host>: run on the computer you sit at, with the Mac that runs herdr as <user@host>.
# Ghostty draws with the fonts and the font map of the computer in front of you, so a MacBook attached over
# ssh needs its own copy of both. Safe to run again.
[ -n "$1" ] || { echo "usage: sh remote-fonts.sh <user@host>"; exit 1; }
c="${GHOSTTY_CONFIG:-$HOME/Library/Application Support/com.mitchellh.ghostty/config.ghostty}"
map=$(ssh "$1" 'grep "^font-codepoint-map" ~/dotfiles/ghostty/config.ghostty') && [ -n "$map" ] ||
  { echo "could not read the font map from $1, nothing changed"; exit 1; }
mkdir -p "$HOME/Library/Fonts" "$(dirname "$c")"
scp -q "$1:Library/Fonts/HerdrAgent*.ttf" "$1:Library/Fonts/D2Coding-Ver*.ttc" "$HOME/Library/Fonts/" ||
  { echo "could not copy the fonts from $1, the config is unchanged"; exit 1; }
touch "$c"; [ -e "$c.bak" ] || cp "$c" "$c.bak"
[ -z "$(tail -c1 "$c")" ] || echo >> "$c" # the last line may lack its newline
printf '%s\n' "$map" | while IFS= read -r line; do grep -qxF "$line" "$c" || printf '%s\n' "$line" >> "$c"; done
echo "done: quit Ghostty with Cmd+Q and open it again (the agents keep running)"
