#!/usr/bin/env bash
# SPL-7510: a START FAIL (exit 11) of a spawn request stops the session it
# started. On 2026-12-08 a login outage parked three queued starts of one ask
# on the login dialog; the queue re-placed the ask, and once the login came
# back every parked session ran the brief too: four lanes, one brief.
#   1. SPAWN_ASK_ID set: exit 11, no "<ID> <PANE>" line, the window gone, the
#      stub's process ended, and it never "did the work" after the dialog
#      cleared; the claim on the id is released.
#   2. CONTROL: a hand spawn (no SPAWN_ASK_ID) keeps its window for a human,
#      as before: exit 11, "<ID> <PANE>" printed, the session comes up once
#      the dialog clears.
# The stub CLI paints claude's "Not logged in" screen until $T_TMP/login-ok
# exists (the login restored), then paints its input box and writes did-work.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
# shellcheck source=../../../tests/wait-event.inc.sh
. "$T_REPO/csi-spl-orc/src/bash/tests/wait-event.inc.sh"
t_sandbox
SW="$T_SCRIPTS/spawn-window.sh"
WD="$T_TMP/plain"; mkdir -p "$WD" "$T_TMP/bin"
export RETIRE_LANE=0 SPOOL_ID_REAP_H=6 SPOOL_BIN=/opt/x/spool SPAWN_ASK_CLAIM=0
unset DRY_RUN SPAWN_MODEL SPAWN_MODEL_MAP SPAWN_TASK_KIND SPAWN_ASK_ID
printf 'env:\n  box:\n    agent_model:\n      default: {}\n      by_kind: {}\n' >"$T_TMP/model.yaml"
export SPOOL_AGENT_MODEL_CNF="$T_TMP/model.yaml"
t_tmux

cat >"$T_TMP/stub-launch.sh" <<EOS
#!/usr/bin/env bash
echo \$\$ >"$T_TMP/\$1.pid"
R='────────'
printf '%s\n' "\$R" '❯ ' "\$R" '  ⏵⏵ bypass permissions on (shift+tab to cycle)          Not logged in · Run /login'
while [ ! -e "$T_TMP/login-ok" ]; do sleep 0.1; done
clear; printf '%s\n' "\$R" '❯ ' "\$R"
echo "\$1" >>"$T_TMP/did-work"
exec sleep 600
EOS
L="$(readlink -f "$T_SCRIPTS")/spawn-claude.sh"
REAL_TMUX="$(command -v tmux)"
cat >"$T_TMP/bin/tmux" <<EOS
#!/usr/bin/env bash
case " \$* " in
  *" new-window "*|*" respawn-pane "*) c="\${@: -1}"; p='$L' r='$T_TMP/stub-launch.sh'; set -- "\${@:1:\$#-1}" "\${c//"\$p"/"\$r"}" ;;
esac
exec "$REAL_TMUX" "\$@"
EOS
chmod +x "$T_TMP/bin/tmux"
sw() { rm -f "$T_TMP/login-ok" "$T_TMP/did-work"; PATH="$T_TMP/bin:$PATH" SPAWN_START_CHECK=1 SPAWN_START_CHECK_WAIT=10 START_CHECK_POLL=0.2 bash "$SW" claude "$1" "$WD" 2>&1; }
pane_of() { tmux -S "$SPOOL_TMUX_SOCKET" list-panes -a -F '#{window_name} #{pane_id}' | awk -v w="$1" '$1 ~ w { print $2 }'; }
worked_or_gone() { [ -s "$T_TMP/did-work" ] || pid_gone "$(cat "$T_TMP/$1.pid")"; }

# --- 1. a spawn request -------------------------------------------------------
out="$(SPAWN_ASK_ID=0123abcd-0000-4000-8000-000000000000 sw CLE-4821)"; rc=$?
eq "1. a spawn request parked on the login dialog: exit 11" 11 "$rc"
has "...named as a START FAIL that stopped its window" "its window is stopped so ask 0123abcd is placed once (SPL-7510)" "$out"
check "...no '<ID> <PANE>' line goes out" bash -c '! grep -qE "^CLE-4821 %[0-9]+$" <<<"$1"' _ "$out"
eq "...its window is gone" "" "$(pane_of CLE-4821)"
: >"$T_TMP/login-ok"
wait_event 15 worked_or_gone CLE-4821
check "...its session's process has ended" pid_gone "$(cat "$T_TMP/CLE-4821.pid")"
check "...and it never ran the brief once the login came back" test ! -s "$T_TMP/did-work"
check "...the claim on the id is released" test ! -d "$SPOOL_ROOT/CLE-4821"

# --- 2. CONTROL: a hand spawn keeps its window --------------------------------
out="$(sw CLE-4822)"; rc=$?
eq "2. CONTROL: a hand spawn on the same dialog: exit 11" 11 "$rc"
check "...the '<ID> <PANE>' line goes out" grep -qE '^CLE-4822 %[0-9]+$' <<<"$out"
hasnt "...no stop" "SPL-7510" "$out"
check "...its window stays for a human" test -n "$(pane_of CLE-4822)"
: >"$T_TMP/login-ok"
wait_event 15 worked_or_gone CLE-4822
eq "...the session comes up once the dialog clears" CLE-4822 "$(cat "$T_TMP/did-work" 2>/dev/null)"

t_done
