#!/bin/sh
# remote-fonts.test.sh: remote-fonts.sh against stand-in ssh and scp, on a config without a final newline
here=$(cd "$(dirname "$0")" && pwd); T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export HOME="$T" PATH="$T/bin:$PATH" GHOSTTY_CONFIG="$T/config"; mkdir -p "$T/bin" "$T/dotfiles/ghostty"
printf '#!/bin/sh\n[ "$1" = down ] && exit 255\nsh -c "$2"\n' > "$T/bin/ssh"
printf '#!/bin/sh\nexit 0\n' > "$T/bin/scp"; chmod +x "$T/bin/ssh" "$T/bin/scp"
remote() { printf '# a comment\nother = 1\nfont-codepoint-map = U+AC00=B\n# BEGIN look\ntheme = %s\n# END look\n' "$1" > "$T/dotfiles/ghostty/config.ghostty"; }
printf 'font-size = 15\ntheme = Mine' > "$T/config"; cp "$T/config" "$T/before"
remote Dark; sh "$here/remote-fonts.sh" down >/dev/null; cmp -s "$T/config" "$T/before" || { echo "FAIL changed without the look"; exit 1; }
sh "$here/remote-fonts.sh" mini >/dev/null; remote Light; sh "$here/remote-fonts.sh" mini >/dev/null; sh "$here/remote-fonts.sh" mini >/dev/null
want='font-size = 15;theme = Mine;font-codepoint-map = U+AC00=B;theme = Light'
got=$(grep -v '^#' "$T/config" | paste -sd';' -)
if [ "$got" = "$want" ] && cmp -s "$T/config.before-herdr" "$T/before"; then echo "ok   $got"; else echo "FAIL want: $want"; echo "      got: $got"; exit 1; fi

# mini: attaches again after a lost link (255), stops when herdr was left on purpose
printf 'alias mini=true\nexport A=1' > "$T/.zshrc"; sh "$here/remote-fonts.sh" me@mini >/dev/null; sh "$here/remote-fonts.sh" me@mini >/dev/null
printf '#!/bin/sh\necho "$*" >> "%s/calls"\n[ $(wc -l < "%s/calls") -ge 3 ] || exit 255\n' "$T" "$T" > "$T/bin/ssh"; printf '#!/bin/sh\n' > "$T/bin/sleep"; chmod +x "$T/bin/sleep"
zsh -c '. "$HOME/.zshrc"; mini; echo "$A"' > "$T/out" 2>&1
got="$(sort -u "$T/calls") x$(grep -c . "$T/calls") $(tail -1 "$T/out") $(grep -c 'mini()' "$T/.zshrc")"
want='-t -o ServerAliveInterval=5 -o ServerAliveCountMax=3 -o ConnectTimeout=10 -o Compression=yes me@mini zsh -lc herdr x3 1 1'
if [ "$got" = "$want" ]; then echo "ok   mini"; else echo "FAIL want: $want"; echo "      got: $got"; exit 1; fi
# minipaste: the image on the clipboard goes to the herdr Mac, its path there on the clipboard; without one, nothing
printf '#!/bin/sh\n[ -e "%s/noimage" ] && exit 1\nfor a; do case "$a" in *POSIX*) f=${a#*file \\"}; printf PNG > "${f%%%%\\"*}" ;; esac; done\n' "$T" > "$T/bin/osascript"
printf '#!/bin/sh\ncat > "%s/clip"\n' "$T" > "$T/bin/pbcopy"; printf '#!/bin/sh\nfor a; do :; done; cat > "%s/sent"; echo "$a" > "%s/did"\n' "$T" "$T" > "$T/bin/ssh"; chmod +x "$T/bin/osascript" "$T/bin/pbcopy"
zsh -c '. "$HOME/.zshrc"; minipaste' >/dev/null 2>&1; f=$(cat "$T/clip"); got="$(cat "$T/sent") $(cat "$T/did") $(ls "$f" 2>/dev/null)"
if [ "$got" = "PNG umask 077; cat > $f " ] && [ "${f#/tmp/herdr-}" != "$f" ]; then echo "ok   minipaste"; else echo "FAIL minipaste: $got, clipboard: $f"; exit 1; fi
rm "$T/clip"; : > "$T/noimage"; zsh -c '. "$HOME/.zshrc"; minipaste' >/dev/null 2>&1; [ -e "$T/clip" ] && { echo "FAIL minipaste without an image"; exit 1; }

# a file that is not UTF-8 keeps every line, and one with half a block is left alone
printf 'export A=1\n# caf\351\nexport B=2\n' > "$T/.zshrc"; printf '#!/bin/sh\nsh -c "$2"\n' > "$T/bin/ssh"
LC_ALL=en_US.UTF-8 sh "$here/remote-fonts.sh" me@mini >/dev/null 2>&1; got=$(LC_ALL=C grep -c '^export' "$T/.zshrc")
printf '# BEGIN from the herdr Mac\nexport A=1\n' > "$T/.zshrc"; sh "$here/remote-fonts.sh" me@mini >/dev/null 2>&1 && got="$got, took half a block"
got="$got $(grep -c '^export' "$T/.zshrc")"; if [ "$got" = '2 1' ]; then echo "ok   strange files"; else echo "FAIL strange files: $got"; exit 1; fi
sh "$here/remote-fonts.sh" 'a;b' >/dev/null 2>&1 && { echo "FAIL took a strange host"; exit 1; }; exit 0
