#!/usr/bin/env bash
# SPL-8649: seat_top_of never climbs into the caller's own ancestors.
#
# Defect: on one box five do_spl_review_ready runs ended rc=141 inside the
# orc-features part (n=5, lanes c-525, c-548, c-567, c-574: each a fixture id
# of test-tmux-close-window-windowless.sh). The test closed a fixture CLI it
# had started itself; seat_top_of climbed from that CLI through the test, the
# feature runner and the gate up to the lane's real launcher
# (`spawn-claude.sh c-567`), and seat_tree_walk, which skips only the caller's
# own chain, took every sibling on the way: the gate's tee (the gate then died
# of SIGPIPE) and the runner's other jobs (their .rc files never written).
#
# Here a fake lane launcher (argv `spawn-claude.sh c-901`) runs a sentinel and
# a closer; the closer ends a CLI of c-901 that it started.
#   1. the top is the CLI itself, not the launcher above the caller
#   2. the walk names neither the launcher nor the sentinel
#   3. after the end the sentinel runs, the CLI is gone
#   4. CONTROL: a seat whose launcher is not the caller's ancestor is still
#      ended from that launcher: the walk names it, both are gone
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
# shellcheck source=../../../tests/wait-event.inc.sh
. "$T_REPO/csi-spl-orc/src/bash/tests/wait-event.inc.sh"
t_sandbox
export TCW_TREE_GRACE=2
P="$T_TMP/p"; mkdir -p "$P"
start_of() { awk '{ sub(/.*\) /, ""); print $20 }' "/proc/$1/stat" 2>/dev/null; }
# Stop what is left by pid AND start time, never a pid that now runs another
# process (the defect's own lesson).
finish() {
  local f p s
  for f in "$P"/*.pid; do
    [ -e "$f" ] || continue
    read -r p s <"$f"
    [ -n "$p" ] && [ "$(start_of "$p")" = "$s" ] && kill -KILL "$p" 2>/dev/null
  done
  t_cleanup
}
trap finish EXIT

# The closer: a CLI of ID as its own child, then the top, the walk and the end.
cat >"$T_TMP/closer.sh" <<'EOS'
#!/usr/bin/env bash
id="$1" P="$2" lib="$3"
SPOOL_AGENT_ID="$id" bash -c 'exec -a claude sleep 300' &
cli=$!
echo "$cli $(awk '{ sub(/.*\) /, ""); print $20 }' "/proc/$cli/stat")" >"$P/cli.pid"
. "$lib/seat-tree.inc.sh"
top="$(seat_top_of "$cli" "$id")"; echo "$top" >"$P/top"
snap="$(seat_tree_walk "$top")"; printf '%s\n' "$snap" >"$P/snap"
seat_tree_end "$snap" >/dev/null 2>&1
echo done >"$P/closed"
EOS
# The lane launcher, named like the real one: a sentinel, then the closer.
mkdir -p "$T_TMP/bin"
cat >"$T_TMP/bin/spawn-claude.sh" <<'EOS'
#!/usr/bin/env bash
P="$3"
exec -a sentinel sleep 300 &
echo "$! $(awk '{ sub(/.*\) /, ""); print $20 }' "/proc/$!/stat")" >"$P/sentinel.pid"
echo "$$ $(awk '{ sub(/.*\) /, ""); print $20 }' "/proc/$$/stat")" >"$P/launcher.pid"
bash "$2" "$1" "$P" "$4"
EOS

bash "$T_TMP/bin/spawn-claude.sh" c-901 "$T_TMP/closer.sh" "$P" "$T_FEAT/lib" </dev/null >/dev/null 2>&1
read -r cli _ <"$P/cli.pid"; read -r sent _ <"$P/sentinel.pid"; read -r launcher _ <"$P/launcher.pid"
eq "1. the top is the CLI, not the lane's launcher above the caller" "$cli" "$(cat "$P/top" 2>/dev/null)"
unnamed() { ! grep -q "^$1 " "$2"; }  # PID SNAPSHOT-FILE
check "2. the walk does not name the launcher" unnamed "$launcher" "$P/snap"
check "2. the walk does not name the sentinel" unnamed "$sent" "$P/snap"
runs() { ! pid_gone "$1"; }
check "3. the sentinel runs after the end" runs "$sent"
check "3. the CLI is gone" wait_event 10 pid_gone "$cli"

# --- 4. CONTROL: a launcher outside the caller's chain stays the top ---------
cat >"$T_TMP/bin/restore-claude.sh" <<'EOS'
#!/usr/bin/env bash
P="$2"
echo "$$ $(awk '{ sub(/.*\) /, ""); print $20 }' "/proc/$$/stat")" >"$P/c-launcher.pid"
SPOOL_AGENT_ID="$1" bash -c 'echo "$$ $(awk '"'"'{ sub(/.*\) /, ""); print $20 }'"'"' "/proc/$$/stat")" >"$0/c-cli.pid"; exec -a claude sleep 300' "$P"
EOS
bash "$T_TMP/bin/restore-claude.sh" c-902 "$P" </dev/null >/dev/null 2>&1 &
wait_event 10 test -s "$P/c-cli.pid"
read -r ccli _ <"$P/c-cli.pid"; read -r claunch _ <"$P/c-launcher.pid"
# shellcheck source=../lib/seat-tree.inc.sh
. "$T_FEAT/lib/seat-tree.inc.sh"
ctop="$(seat_top_of "$ccli" c-902)"
eq "4. CONTROL: the top is the seat's launcher" "$claunch" "$ctop"
csnap="$(seat_tree_walk "$ctop")"
has "4. CONTROL: the walk names the CLI" "$ccli " "$csnap"
seat_tree_end "$csnap" >/dev/null 2>&1
check "4. CONTROL: the CLI is gone" wait_event 10 pid_gone "$ccli"
check "4. CONTROL: the launcher is gone" wait_event 10 pid_gone "$claunch"
t_done
