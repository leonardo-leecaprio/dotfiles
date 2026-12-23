#!/bin/sh
# test.sh: card.sh usage against stubbed iostat, vm_stat, sysctl, df and herdr, at each colour threshold
here=$(cd "$(dirname "$0")" && pwd)
export T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export HOME="$T" PATH="$T:$PATH"
stub() { printf '#!/bin/sh\n%s\n' "$2" > "$T/$1"; chmod +x "$T/$1"; }
stub iostat 'printf "      cpu    load average\n us sy id   1m   5m   15m\n  0  0100  1.00 1.00 1.00\n%s  1.00 1.00 1.00\n" "$CPU"'
# 1000 pages of 16384 bytes: 400 - 50 + 200 + 170 used = 72%
stub vm_stat 'echo "Mach Virtual Memory Statistics: (page size of 16384 bytes)
Pages wired down:                200.
Pages purgeable:                  50.
Anonymous pages:                 400.
Pages stored in compressor:      999.
Pages occupied by compressor:    170."'
stub sysctl 'case "$2" in hw.memsize) echo 16384000 ;; *) echo "$PRESSURE" ;; esac'
stub df 'printf "Filesystem 1G-blocks Used Available Capacity\n/dev/disk3s5 460 279 %s 64%%\n" "$DISK"'
stub herdr 'if [ "$2" = list ]; then echo "{\"result\":{\"workspaces\":[{\"workspace_id\":\"w1\"},{\"workspace_id\":\"w2\"}],\"panes\":[]}}"; else echo "$*" >> "$T/log"; fi'
fail=0
# check <iostat's us sy id> <pressure level> <free GB> <non-empty tokens the first workspace must get>
check() {
  : > "$T/log"
  CPU=$1 PRESSURE=$2 DISK=$3 sh "$here/card.sh" usage
  got=$(grep ' w1 .*--ttl-ms 30000 ' "$T/log" | sed 's/ --token /\n/g' | grep '=.' | paste -sd' ' -)
  if [ "$got" = "$4" ]; then echo "ok   $got"; else echo "FAIL want: $4"; echo "      got: $got"; fail=1; fi
}
check '  0  0100' 1 157 'card_cpu_n=cpu 0% card_mem_n=mem 72% card_disk_n=157G free'
check ' 80  9 11' 1 60 'card_cpu_n=cpu 89% card_mem_n=mem 72% card_disk_n=60G free'
check ' 80 10 10' 2 59 'card_cpu_mid=cpu 90% card_mem_mid=mem 72% card_disk_mid=59G free'
check ' 76 24  0' 4 40 'card_cpu_mid=cpu 100% card_mem_crit=mem 72% card_disk_mid=40G free'
check '  4  4 92' 1 39 'card_cpu_n=cpu 8% card_mem_n=mem 72% card_disk_crit=39G free'
# the other workspace gets the rule, and its usage tokens cleared in case it was first until now
grep ' w2 .*--ttl-ms 30000 ' "$T/log" | grep -q ' card_cpu_n= .* card_disk_crit= --token card_rule=┄\{28\}$' || { echo "FAIL rule on w2: $(grep ' w2 ' "$T/log")"; fail=1; }
exit $fail
