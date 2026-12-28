#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the watchdog leaves a seat alone while it is still starting
#          (SPL-9824, spec 093 6.2). a-818 on one box, 2026-12-28 (n=1): its
#          lifetime folder was made at 03:20:19Z, S3 hit at 03:20:26Z ("runs
#          only 'sh', no harness process"), the restart came at 03:20:32Z and
#          the first session entry at 03:20:37Z. The start grace read only the
#          harness process and its heartbeat, which do not exist yet; the
#          stamp is now the age of the pane's own process (spawn and restart
#          both open a new window).
#   1. that timeline: a stale S3 count of the id's earlier life, the pane 7 s
#      old -> SKIP start grace, no takeover; 13 s old: the same; the harness
#      up at 18 s: no takeover
#   2. the same seat past the grace, still no harness: S3 takes it over
#   3. no grace: a stale pane of a reused id whose registry row and lifetime
#      folder are fresh; no age, an unreadable one, one in the future
#   4. a dry watchdog: the same SKIP inside the grace, HIT S3 past it, no start
#   5. do_spl_agent_restart: a harness that comes up between the verdict and
#      the restart stops it, a lane and a seat: nothing spawned, the pane
#      kept, the harness named in rotate.log. Controls: none came up ->
#      spawned; a job the ended session left behind (s3.sh) is no harness
#      -> spawned
# The clock is LEASE_NOW and the ps stub's etimes; nothing real is touched.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
# shellcheck source=wait-event.inc.sh
source "$TEST_DIR/wait-event.inc.sh"
fails=0
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
T0=1798428026   # 2026-12-28T03:20:26Z
S="$T/spool"; D="$S/dispatch"; ID="a-818"; PANE=%5361; PANE_PID=9361
mkdir -p "$T/bin" "$S"
printf 'SPOOL_AGENT_USER=%s\nSPOOL_BOX_USER=%s\nSPOOL_BOX_TAG=box1\nSPOOL_DESK_BOX=box1\n' "$(id -un)" "$(id -un)" > "$S/box.env"
printf '#!/usr/bin/env bash\ncat "%s/ps"\n' "$T" > "$T/bin/ps"
cat > "$T/bin/tmux" <<'EOS'
#!/usr/bin/env bash
case "$1" in
  list-panes) if [[ "$*" == *'#{pane_pid} #{pane_id}'* ]]; then awk -F'\t' '{print $2" "$1}' "$T/panes"; else cat "$T/panes"; fi ;;
  capture-pane) cat "$T/screen" ;;
  display-message) [[ "$*" == *window_name* ]] && cut -f4 "$T/panes" || cut -f1 "$T/panes" ;;
  rename-window|kill-window) echo "$*" >> "$T/tmux.log" ;;
esac
EOS
printf '#!/usr/bin/env bash\necho "takeover $ID $CAUSE" >> "%s/takeovers"\n' "$T" > "$T/bin/takeover"
printf '#!/usr/bin/env bash\necho "spawn $2" >> "%s/spawned"\n' "$T" > "$T/bin/spawn"
chmod +x "$T/bin/"*
export T S ID PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$S" SPOOL_BOX_ENV="$S/box.env" LEASE_PROC_ROOT="$T/proc" \
  WD_PS_CMD="$T/bin/ps" ROTATE_TMUX="$T/bin/tmux" WD_SEND=true WD_TAKEOVER_CMD="$T/bin/takeover" LEASE_TRANSCRIPT_CMD=true \
  LOGIN_STATE_DIR="$T/lc" ROTATE_SPAWN="$T/bin/spawn" ROTATE_RUN=true PEER_RUN=true ROTATE_KILL=true ROTATE_AI=true \
  ROTATE_AS_AGENT_DIRECT=1 ROTATE_POLL=1 WD_START_WAIT=1 ROTATE_TRANSCRIPT="$T/none.jsonl" HANDOFF_CAPTURE_CMD=true
unset SPOOL_AGENT_ID REQ_FROM WD_EVIDENCE DRY_RUN
# seat <pane age>: the seat's window, a sh in front and no harness
seat() {
  rm -rf "$D" "${S:?}/${ID:?}" "$S/peer" "$T/proc" "$T/takeovers" "$T/spawned" "$T/tmux.log"
  mkdir -p "$D/wd" "$S/$ID/lifetime" "$S/$ID/inbox" "$S/peer" "$T/proc" "$T/wt"
  printf '%s\t%s\t$1\t%s@box1 a lane\tsh\t@1\n' "$PANE" "$PANE_PID" "$ID" > "$T/panes"
  echo 'starting' > "$T/screen"
  printf '%s\tagy\t%s\t%s\t20261228T032019Z\tc-001\n' "$ID" "$PANE" "$T/wt" > "$S/registry.tsv"
  age "$1"
}
age() { echo "$PANE_PID 1 $1 sh" > "$T/ps"; }
harness() {  # harness <pid> <age> <comm>: a process that carries the id, under the pane
  echo "$1 $PANE_PID $2 $3" >> "$T/ps"
  mkdir -p "$T/proc/$1"; echo "$3" > "$T/proc/$1/comm"; printf 'SPOOL_AGENT_ID=%s\0' "$ID" > "$T/proc/$1/environ"
}
wd() {  # wd <now>: one tick
  LEASE_NOW="$1" WD_TICKS=1 WD_TICK=100 DRY_RUN="${DRY:-0}" WD_SCRIPT_TIMEOUT=60 bash -c '
    do_log() { echo "$*"; }
    source "$PROJ_PATH/src/bash/run/spl-watchdog.func.sh"
    do_spl_watchdog' 2>&1
}
stale_hit() { echo "S3 1" > "$D/wd/$ID.hits"; }
started() { [[ -s "$T/takeovers" ]]; }
no_start() { ! grep -q " TAKEOVER $ID " "$D/wd.log" 2>/dev/null && ! started; }

# ---- 1. the a-818 timeline ----------------------------------------------------------
seat 7; stale_hit
out="$(wd "$T0")"
grep -q "$ID SKIP start grace: pane 7s old" <<<"$out" && no_start && pass "1 the pane 7 s old, no harness yet: start grace, no takeover" || fail "1 at 7 s: $out"
age 13; out="$(wd $((T0 + 6)))"
grep -q "$ID SKIP start grace: pane 13s old" <<<"$out" && no_start && pass "1 the pane 13 s old: still in its grace" || fail "1 at 13 s: $out"
age 18; harness 4818 1 agy; out="$(wd $((T0 + 11)))"
grep -q "$ID SKIP start grace: session 1s old" <<<"$out" && no_start && pass "1 the harness is up at 18 s: its own grace, never taken over" || fail "1 at 18 s: $out"

# ---- 2. the harness never comes up ---------------------------------------------------
seat 179; out="$(wd "$T0")"
grep -q "$ID SKIP start grace" <<<"$out" && pass "2 179 s: the last second of the grace" || fail "2 at 179 s: $out"
age 180; out="$(wd $((T0 + 1)))"
grep -q "$ID OK (pending S3 1/2" <<<"$out" && pass "2 180 s: the grace is over, S3 counts from 1" || fail "2 at 180 s: $out"
age 210; out="$(wd $((T0 + 31)))"; wait_event 30 started
grep -q "$ID HIT S3 .*no harness process carries $ID" <<<"$out" && grep -qx "takeover $ID S3" "$T/takeovers" &&
  pass "2 210 s, still no harness: taken over" || fail "2 at 210 s: $out"

# ---- 3. no grace ----------------------------------------------------------------------
for a in 86400 "" x -30; do
  seat "$a"; stale_hit
  out="$(wd "$T0")"; wait_event 30 started
  grep -q "$ID HIT S3" <<<"$out" && started && pass "3 pane age '$a', a fresh registry row and lifetime folder: no grace, taken over" || fail "3 age '$a': $out"
done
seat 7; : > "$T/ps"; stale_hit
out="$(wd "$T0")"; wait_event 30 started
started && pass "3 the pane's process is not in the ps dump: no grace, taken over" || fail "3 no ps line: $out"

# ---- 4. a dry watchdog ---------------------------------------------------------------
seat 7; stale_hit; out="$(DRY=1 wd "$T0")"
grep -q "$ID SKIP start grace: pane 7s old" <<<"$out" && ! started && pass "4 dry: the same start grace" || fail "4 dry in grace: $out"
seat 200; stale_hit; out="$(DRY=1 wd "$T0")"
grep -q "$ID HIT S3" <<<"$out" && ! started && pass "4 dry: HIT S3 past the grace, nothing started" || fail "4 dry past it: $out"

# ---- 5. the last look before the restart ----------------------------------------------
# restart [late pid]: the handoff step stands between the gate and the spawn;
# with a pid, the harness comes up there
restart() {
  LATE="${1:-}" LEASE_NOW="$T0" CAUSE=S3 DRY_RUN=0 bash -c '
    do_log() { echo "$*"; }
    source "$PROJ_PATH/src/bash/run/spl-agent-restart.func.sh"
    do_spl_lane_wip_push() { :; }
    do_spl_agent_handoff() {
      [[ -n "$LATE" ]] || return 0
      mkdir -p "$T/proc/$LATE"; echo agy > "$T/proc/$LATE/comm"; printf "SPOOL_AGENT_ID=%s\0" "$ID" > "$T/proc/$LATE/environ"
    }
    do_spl_agent_restart' 2>&1
}
stopped() {  # stopped <desc> <out> <rc>
  [[ "$3" != 0 && ! -e "$T/spawned" && ! -e "$T/tmux.log" ]] && grep -q "RS-SPAWN SKIP .*pid 4819 (agy)" "$D/rotate.log" &&
    pass "$1" || fail "$1: rc $3 $2"
}
seat 210; out="$(restart 4819)"; rc=$?
stopped "5 a lane's harness came up after the verdict: nothing spawned, the pane kept, pid 4819 logged" "$out" "$rc"
seat 210; printf '%s\n' "$ID" > "$S/peer/seats"; out="$(restart 4819)"; rc=$?
stopped "5 a seat: the same" "$out" "$rc"
rm -f "$S/peer/seats"
seat 210; out="$(restart)"
grep -qx "spawn $ID" "$T/spawned" && pass "5 control: no harness came up: spawned" || fail "5 control: $out"
seat 210; harness 4820 200 node; sed -i "s/^4820 $PANE_PID /4820 1 /" "$T/ps"
echo "Restored agy session '$ID' ended. Pane kept open so the" > "$T/screen"
out="$(restart)"
grep -qx "spawn $ID" "$T/spawned" && pass "5 control: a job left behind is no harness: spawned" || fail "5 left behind: $out"

echo "wd-start-grace: $fails failure(s)"
[[ $fails -eq 0 ]]
