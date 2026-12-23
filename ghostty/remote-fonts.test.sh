#!/bin/sh
# remote-fonts.test.sh: remote-fonts.sh against stand-in ssh and scp, on a config without a final newline
here=$(cd "$(dirname "$0")" && pwd); T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export HOME="$T" PATH="$T/bin:$PATH" GHOSTTY_CONFIG="$T/config"; mkdir "$T/bin"
printf '#!/bin/sh\n[ "$1" = down ] && exit 255\nprintf "font-codepoint-map = U+E1A0=A\\nfont-codepoint-map = U+AC00=B\\n"\n' > "$T/bin/ssh"
printf '#!/bin/sh\nexit 0\n' > "$T/bin/scp"; chmod +x "$T/bin/ssh" "$T/bin/scp"
printf 'theme = X\nfont-size = 15' > "$T/config"; cp "$T/config" "$T/before"
sh "$here/remote-fonts.sh" down >/dev/null; cmp -s "$T/config" "$T/before" || { echo "FAIL changed without the map"; exit 1; }
sh "$here/remote-fonts.sh" mini >/dev/null; sh "$here/remote-fonts.sh" mini >/dev/null
want='theme = X;font-size = 15;font-codepoint-map = U+E1A0=A;font-codepoint-map = U+AC00=B'
got=$(paste -sd';' - < "$T/config")
if [ "$got" = "$want" ] && cmp -s "$T/config.bak" "$T/before"; then echo "ok   $got"; else echo "FAIL want: $want"; echo "      got: $got"; exit 1; fi
