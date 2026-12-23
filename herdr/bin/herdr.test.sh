#!/bin/sh
# herdr.test.sh: the guard in front of herdr, with a stand-in for the real one; the live server is only named, never called
here=$(cd "$(dirname "$0")" && pwd); T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; fail=0; export T
live=$(eval echo "~$(id -un)")/.config/herdr/herdr.sock; [ -e "$live" ] || { echo "skip: no live server"; exit 0; }
cat > "$T/herdr" <<'Y'
#!/bin/sh
[ "$1 $2$BROKEN" = "api snapshot1" ] && { echo '{"result":{}}'; exit; }
[ "$1 $2" = "api snapshot" ] && { echo '{"result":{"snapshot":{"workspaces":[{"workspace_id":"w1"},{"workspace_id":"w2"}],"tabs":[{"tab_id":"w1:t1"},{"tab_id":"w2:t1"}],"agents":[{"agent":"claude","agent_status":"working","pane_id":"w1:p1","tab_id":"w1:t1","workspace_id":"w1","terminal_title_stripped":"작업"}]}}}'; exit; }
printf '[%s]' "$@" >> "$T/did"
Y
chmod +x "$T/herdr"; export PATH="$here:$T:/usr/bin:/bin" HERDR_SOCKET_PATH="$live"; unset HERDR_CLOSE_AGENTS
# try <name> <what reaches the real herdr> <command ...>
try() { name=$1 want=$2; shift 2; : > "$T/did"; "$@" < /dev/null > /dev/null 2>&1; got=$(cat "$T/did"); if [ "$got" = "$want" ]; then echo "ok   $name"; else echo "FAIL $name, want: $want, got: $got"; fail=1; fi; }
try 'a workspace with an agent stays' '' herdr workspace close w1
try 'so do its tab and pane' '' sh -c 'herdr tab close w1:t1; herdr pane close w1:p1'
try 'the server stays' '' herdr server stop
try 'with options too' '' sh -c 'herdr workspace close w1 --group; herdr worktree remove --workspace w1; herdr worktree remove --workspace w1 --force; herdr --session default workspace close w1; herdr --session=default workspace close w1'
try 'a group may hold agents elsewhere' '' herdr workspace close w2 --group
# herdr picks the server of these by name, whatever HERDR_SOCKET_PATH says
try 'the default session stays' '' env HERDR_SOCKET_PATH="$T/x.sock" sh -c 'herdr session stop default; herdr session stop default --json'
try 'a test session may go' '[session][stop][mytest][session][delete][mytest][--session][mytest][workspace][close][w1]' sh -c 'herdr session stop mytest; herdr session delete mytest; herdr --session mytest workspace close w1'
try 'one that cannot be checked stays' '' env BROKEN=1 herdr workspace close w1
try 'one without an agent may go' '[workspace][close][w2][worktree][remove][--workspace][w2]' sh -c 'herdr workspace close w2; herdr worktree remove --workspace w2'
# a terminal means a person, but not when an agent has started it
try 'a person at a terminal may' '[workspace][close][w1]' env -u CLAUDECODE -u CODEX_THREAD_ID script -q /dev/null herdr workspace close w1
try 'an agent in a terminal may not' '' env CLAUDECODE=1 script -q /dev/null herdr workspace close w1
try 'on request' '[workspace][close][w1]' env HERDR_CLOSE_AGENTS=1 herdr workspace close w1
try 'on another server' '[workspace][close][w1]' env HERDR_SOCKET_PATH="$T/x.sock" herdr workspace close w1
try 'with another HOME alone it is still the live one' '' env HOME="$T" herdr workspace close w1
try 'everything else, word for word' '[pane][run][w1:p1][a "b"  c]' herdr pane run w1:p1 'a "b"  c'
# the accident: a script that lists the old workspaces and closes them, with only HOME changed
try 'the script of 2026-12-23' '' sh -c 'h() { HOME=$T herdr "$@"; }; for o in $(h api snapshot | sed "s/.*workspaces\":\[{\"workspace_id\":\"\([^\"]*\).*/\1/"); do h workspace close $o; done'
exit $fail
