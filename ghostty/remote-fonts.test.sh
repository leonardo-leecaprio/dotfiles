#!/bin/sh
# remote-fonts.test.sh: remote-fonts.sh against stand-in ssh and scp, on a config without a final newline
here=$(cd "$(dirname "$0")" && pwd); T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
# only system tools and the stand-ins: a terminal-notifier installed here would start the alert follower
export HOME="$T" PATH="$T/bin:/usr/bin:/bin" GHOSTTY_CONFIG="$T/config"; mkdir -p "$T/bin" "$T/dotfiles/ghostty"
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

# with terminal-notifier: each alert line the herdr Mac sends becomes a notification that opens its agent; a line
# that names no pane, or comes again after the herdr Mac trimmed the file, is dropped; a title that terminal-notifier
# would read as something else is escaped; Ghostty's own notifications are turned off
printf '#!/bin/sh\nfor a; do printf "%%s|" "$a"; done >> "%s/notes"; echo >> "%s/notes"\n' "$T" "$T" > "$T/bin/terminal-notifier"
printf '#!/bin/sh\nprintf "1798000002\\tw1:p2\\tPII 성능\\t끝났습니다\\n1798000002\\tw1;x\\tbad\\tline\\n1798000001\\tw1:p3\\told\\tline\\n1798000002\\tw1:p2\\tPII 성능\\tagain\\n1798000003\\tw1:p3\\t[WIP] 배포\\t끝났습니다\\n"\n' > "$T/bin/ssh"; printf '#!/bin/sh\n' > "$T/bin/lsappinfo"
chmod +x "$T/bin/terminal-notifier" "$T/bin/lsappinfo"; printf '#!/bin/sh\nsh -c "$2"\n' > "$T/bin/ssh.look"
mv "$T/bin/ssh" "$T/bin/ssh.alerts"; mv "$T/bin/ssh.look" "$T/bin/ssh"; chmod +x "$T/bin/ssh" "$T/bin/ssh.alerts"; remote Light
: > "$T/.zshrc"; sh "$here/remote-fonts.sh" me@mini >/dev/null; mv "$T/bin/ssh.alerts" "$T/bin/ssh"
zsh -c '. "$HOME/.zshrc"; minialerts; wait' >/dev/null 2>&1; /bin/sleep 0.5
got="$(cat "$T/notes" 2>/dev/null) $(grep -c '^desktop-notifications = false' "$T/config")"
want='-title|PII 성능|-message|끝났습니다|-group|herdr-w1:p2|-activate|com.mitchellh.ghostty|-execute|ssh -o BatchMode=yes -o ConnectTimeout=10 me@mini "zsh -lc '"'"'herdr agent focus w1:p2'"'"'"|
-title|\[WIP] 배포|-message|끝났습니다|-group|herdr-w1:p3|-activate|com.mitchellh.ghostty|-execute|ssh -o BatchMode=yes -o ConnectTimeout=10 me@mini "zsh -lc '"'"'herdr agent focus w1:p3'"'"'"| 1'
if [ "$got" = "$want" ]; then echo "ok   alerts"; else echo "FAIL alerts, want: $want"; echo "      got: $got"; exit 1; fi
rm "$T/bin/terminal-notifier"; printf '#!/bin/sh\nsh -c "$2"\n' > "$T/bin/ssh"

# a file that is not UTF-8 keeps every line, and one with half a block is left alone
printf 'export A=1\n# caf\351\nexport B=2\n' > "$T/.zshrc"; printf '#!/bin/sh\nsh -c "$2"\n' > "$T/bin/ssh"
LC_ALL=en_US.UTF-8 sh "$here/remote-fonts.sh" me@mini >/dev/null 2>&1; got=$(LC_ALL=C grep -c '^export' "$T/.zshrc")
printf '# BEGIN from the herdr Mac\nexport A=1\n' > "$T/.zshrc"; sh "$here/remote-fonts.sh" me@mini >/dev/null 2>&1 && got="$got, took half a block"
got="$got $(grep -c '^export' "$T/.zshrc")"; if [ "$got" = '2 1' ]; then echo "ok   strange files"; else echo "FAIL strange files: $got"; exit 1; fi
sh "$here/remote-fonts.sh" 'a;b' >/dev/null 2>&1 && { echo "FAIL took a strange host"; exit 1; }; exit 0
