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
if [ "$got" = "$want" ] && cmp -s "$T/config.bak" "$T/before"; then echo "ok   $got"; else echo "FAIL want: $want"; echo "      got: $got"; exit 1; fi
