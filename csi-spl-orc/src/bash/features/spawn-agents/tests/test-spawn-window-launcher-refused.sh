#!/usr/bin/env bash
# SPL-8103: a live spawn the launcher refuses (_sp_fail) is a failed start,
# never a placed one. _sp_fail keeps its pane open on a shell for a human, so
# the pane never ends: before, a claude start timed out its start check (rc 4,
# a WARN), an agy start skipped it, and both printed "<ID> <PANE>" with exit
# 0, so the placer closed the ask as placed and never retried it. Now the
# launcher writes "refused: <why>" to SPAWN_START_FILE and spawn-window reads it.
#   1. claude, a spawn request (SPAWN_ASK_ID): exit 19 at once (no 45 s
#      timeout), the launcher's why on stderr, no "<ID> <PANE>" line, the
#      window gone and the claim released, so the ask goes back in line.
#   2. claude, a hand spawn: exit 19, no "<ID> <PANE>" line, the window kept
#      for a human to read its ERROR.
#   3. agy (no input-box check), a spawn request: exit 19, the same refusal.
#   4. CONTROL: agy, a launcher that reaches its CLI: exit 0, "<ID> <PANE>".
#   5. CONTROL: claude, a launcher that reaches its CLI: exit 0, "<ID> <PANE>".
# The stub launcher sources the real spawn-core.inc.sh: case 1..3 call its
# _sp_fail, case 4..5 its _sp_start_mark, as the real launch does before exec.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
SW="$T_SCRIPTS/spawn-window.sh"
WD="$T_TMP/plain"; mkdir -p "$WD" "$T_TMP/bin"
export RETIRE_LANE=0 SPOOL_ID_REAP_H=6 SPOOL_BIN=/opt/x/spool SPAWN_ASK_CLAIM=0
unset DRY_RUN SPAWN_MODEL SPAWN_MODEL_MAP SPAWN_TASK_KIND SPAWN_ASK_ID SPAWN_START_FILE
printf 'env:\n  box:\n    agent_model:\n      default: {}\n      by_kind: {}\n' >"$T_TMP/model.yaml"
export SPOOL_AGENT_MODEL_CNF="$T_TMP/model.yaml"
t_tmux

CORE="$(readlink -f "$T_SCRIPTS")/spawn-core.inc.sh"
cat >"$T_TMP/stub-launch.sh" <<EOS
#!/usr/bin/env bash
. '$CORE'
if [ "\$(cat '$T_TMP/mode')" = refuse ]; then
  _sp_fail "git worktree add FAILED (rv=128)"
fi
_sp_start_mark launched
R='────────'
printf '%s\n' "\$R" '❯ ' "\$R"
exec sleep 600
EOS
S="$(readlink -f "$T_SCRIPTS")"
REAL_TMUX="$(command -v tmux)"
cat >"$T_TMP/bin/tmux" <<EOS
#!/usr/bin/env bash
case " \$* " in
  *" new-window "*|*" respawn-pane "*) c="\${@: -1}"; r='$T_TMP/stub-launch.sh'
    c="\${c//'$S/spawn-claude.sh'/"\$r"}"; c="\${c//'$S/spawn-agy.sh'/"\$r"}"
    set -- "\${@:1:\$#-1}" "\$c" ;;
esac
exec "$REAL_TMUX" "\$@"
EOS
chmod +x "$T_TMP/bin/tmux"
sw() { echo "$1" >"$T_TMP/mode"; PATH="$T_TMP/bin:$PATH" SPAWN_START_CHECK=1 SPAWN_START_CHECK_WAIT=60 START_CHECK_POLL=0.2 bash "$SW" "$2" "$3" "$WD" 2>&1; }
pane_of() { tmux -S "$SPOOL_TMUX_SOCKET" list-panes -a -F '#{window_name} #{pane_id}' | awk -v w="$1" '$1 == w { print $2 }'; }
ASK=0123abcd-0000-4000-8000-000000000000

# --- 1. claude, a spawn request ------------------------------------------------
out="$(SPAWN_ASK_ID=$ASK sw refuse claude c-821)"; rc=$?
eq "1. claude spawn request, the launcher refused: exit 19" 19 "$rc"
has "...the launcher's why on stderr" "the launcher refused the start: git worktree add FAILED (rv=128)" "$out"
has "...named for the placer: the ask goes back in line" "ask 0123abcd goes back in line (SPL-8103)" "$out"
hasnt "...never the 45 s start check WARN" "(start check)" "$out"
check "...no '<ID> <PANE>' line goes out" bash -c '! grep -qE "^c-821 %[0-9]+$" <<<"$1"' _ "$out"
eq "...its window is gone" "" "$(pane_of c-821)"
check "...the claim on the id is released" test ! -d "$SPOOL_ROOT/c-821"

# --- 2. claude, a hand spawn ---------------------------------------------------
out="$(sw refuse claude c-822)"; rc=$?
eq "2. claude hand spawn, the launcher refused: exit 19" 19 "$rc"
has "...the launcher's why on stderr" "git worktree add FAILED (rv=128)" "$out"
check "...no '<ID> <PANE>' line goes out" bash -c '! grep -qE "^c-822 %[0-9]+$" <<<"$1"' _ "$out"
check "...its window stays for a human to read the ERROR" test -n "$(pane_of c-822)"

# --- 3. agy, a spawn request -----------------------------------------------------
out="$(SPAWN_ASK_ID=$ASK sw refuse agy auto)"; rc=$?
eq "3. agy spawn request, the launcher refused: exit 19" 19 "$rc"
has "...the launcher's why on stderr" "the launcher refused the start: git worktree add FAILED (rv=128)" "$out"
check "...no '<ID> <PANE>' line goes out" bash -c '! grep -qE "^a-[0-9]{3} %[0-9]+$" <<<"$1"' _ "$out"

# --- 4. CONTROL: agy, the launcher reaches its CLI -------------------------------
out="$(SPAWN_ASK_ID=$ASK sw ok agy auto)"; rc=$?
eq "4. CONTROL agy spawn request that starts: exit 0" 0 "$rc"
check "...'<ID> <PANE>' goes out" grep -qE '^a-[0-9]{3} %[0-9]+$' <<<"$out"
hasnt "...no refusal" "refused" "$out"

# --- 5. CONTROL: claude, the launcher reaches its CLI ----------------------------
out="$(SPAWN_ASK_ID=$ASK sw ok claude c-825)"; rc=$?
eq "5. CONTROL claude spawn request that starts: exit 0" 0 "$rc"
check "...'<ID> <PANE>' goes out" grep -qE '^c-825 %[0-9]+$' <<<"$out"
check "...its window is up" test -n "$(pane_of c-825)"

t_done
