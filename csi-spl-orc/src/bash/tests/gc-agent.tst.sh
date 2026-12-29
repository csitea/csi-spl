#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the GC agent of a box (do_spl_gc, spl-gc.func.sh; owner HUM-10,
#          t1 91a36ace), in a sandbox: tmux is a stub keeping windows in a
#          file, the spool send and the restart are stubs. Nothing real is
#          touched. The action runs under `set -E` + an ERR trap: a lint on strays, ./run clears its own.
#   1. the slot's vendor comes from cnf/gc/gc.conf: :00 claude, :30 grok,
#      :47 grok; a cnf that swaps them swaps the vendor (not hard-coded)
#   2. COUNTING: two starts in one slot = 1 GC window, the second SKIPs;
#      CONTROL: the window gone, the next start opens a 2nd one (the count
#      can see two)
#   3. a GC older than GC_MAX_AGE is ended before the next start
#   4. gc-cron.sh: a minute that is no slot runs nothing; the manifest row
#   5. the owner's 3-minute cap: begin, poke at +100 s delivered, poke at
#      +200 s refused (CAP, exit 4); no begin = refused
#   6. restart: never poked = refused; poked in this pass = refused; poked on
#      an earlier pass, no progress = do_spl_agent_restart CAUSE=gc; moved
#      since the poke = no restart
#   7. a role seat and a human hold are refused
#   8. close-ask: one note to the orchestrator, a second in 24 h refused
#   9. done: one summary line to c-001 and the GC window closed
#  10. scan: this box's agents only, an ACCEPTED lane hinted done
#  11. gc-session.sh: which CLIs exist is probed as the agent user (bare
#      *_BIN names count); grok missing on the box = the cnf fallback (claude),
#      bypass flags, the fixed prompt file; the prompt judges a seat's
#      permission mode from its process args, never a pane footer (SPL-7566)
#      agy starts on the cnf env.box.agent_model, never the CLI default
#      (SPL-8132: agy GC passes ran gemini-4-carbon-medium); CONTROL: no model named = no --model
#  13. agy (SPL-2443): heartbeat progress unknown (`-`). Moved since the poke
#      (pane changed, a post) = no restart; truly frozen = today's restart;
#      an id with two panes is judged in the one its live harness (env
#      SPOOL_AGENT_ID) runs in, never the kept old pane at bash
#  14. the start check (b04-02): the :30 grok pane stopped on grok's weekly
#      limit menu = that window ended, claude started in a new one and written
#      to the run file, a FALLBACK line naming the dialog; the fallback on a
#      dialog too = FAIL, no third start; no input box in the wait = kept.
#      The stub screen draws no input box, so the suite waits
#      GC_START_CHECK_S=0 s (one look) unless a case says otherwise
#  17. the instance agent kinds (SPL-5241, owner HUM-10 t1 476aff8f: grok off):
#      the :30 grok slot with grok off = claude, one FALLBACK line naming the
#      setting; paused = claude; a failed read (hub error, junk, no fleet) =
#      claude, never grok (also a junk agent_kinds_paused, and no hub client:
#      the real spl_lane_init with no LEASE_ENV); a dry run says it and logs nothing; CONTROL: grok
#      on (qwen off) = grok as today; COUNT: the :00 claude slot reads nothing
#      The hub is a stub (LANE_HUB_CMD): kinds off [] unless a case says otherwise
#  18. one id, two boxes, and seats idle by design (SPL-5317): AGENT_ID
#      c-507@sat on box-a's GC, which has its own c-507 = refused, the log
#      names both seats, nothing sent; a GC_HINT with a bare id, or about
#      c-507@sat while poking c-507 here = refused; CONTROL: all qualified to
#      this box = delivered, the body naming c-507@box-a. An owner pane seat
#      (c-004's brief line) = hinted idle by design, poke / restart /
#      close-ask refused; a standing seat (heading, "Standing seat: stay up",
#      lifetime/standing, "# Brief: the standing ... seat", a bare "# Seat
#      brief" heading, the lane rotation's one rule SPL-5577) = no close-ask;
#      CONTROL: a plain lane, and lanes whose title or heading only names a
#      standing seat, are closed. A box tag != its machine: <id>@<machine> is
#      this box for begin and poke
#  19. a slot per box and hour (SPL-5600, owner HUM-10 t1 4ffc314b "And also
#      anti-gravity from time to time"), on the SHIPPED cnf/gc/gc.conf: a box
#      that is not sat (box-b stands for the <pc box>) = agy at 03/09/15/21:30,
#      grok at 04:30, claude at 03:00, agy at 03:47; sat = grok at 03:30 and
#      21:30; agy off = the claude FALLBACK. A box= line: box-b agy, sat grok
#      (CONTROL for the box filter); the most specific line wins in any order;
#      an old-format cnf unchanged; a junk box= / hours= / word / key twice =
#      refused, the line named. The other sections run on the shipped cnf
#      minus its hours= lines (H0 is 21:00, an agy hour), so they keep
#      testing the :00 claude / :30 grok mechanics
#  20. the weekly hold (SPL-6929, alert SPL-6850): the :30 grok slot with
#      this box's grok reading at or over grok's mark (the box pick's reader
#      and spl_box_quota_max, read here from the shipped cnf, never a literal)
#      = claude, one FALLBACK line naming the reading; one under it = grok;
#      no reading, or one whose reset
#      passed = grok as today. The reading is faked through LANE_QUOTA_CMD
#      (suite default: none), the login mode through LOGIN_STATE_DIR
#  21. a lander in a LAND FREEZE (SPL-9426): its brief has a line starting
#      LAND FREEZE and no dispatch seat has sent it a RELEASE since = hinted
#      "waits for its turn", poke / restart / close-ask refused. A HOLD that
#      names the RELEASE, c-001's RELEASE GO, a peer's RELEASE, a RELEASE ORDER
#      note and one older than the brief are no RELEASE. CONTROL: released (the
#      holders' real wordings, on any task) and no freeze line = as today
#  15. close-ask with a landed claim (SPL-3270), in a throwaway repo: a sha
#      on origin/master = sent; a sha on a side branch only = refused, nothing
#      sent; an 8-hex msg id that is no commit = sent; no sha = sent
#  22. a seat registered on this box with no window (SPL-7744) = NONE, exit 3,
#      naming its restore; held by its work window = NONE, wait for the open
#      edge. CONTROL: no registry row, a retired row only, or a row of
#      another box = "not an agent of this box"
#------------------------------------------------------------------------------
# shellcheck disable=SC2034 # rc, old, gp and out are read inside the check strings (eval)
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
check() { if eval "$2"; then pass "$1"; else fail "$1"; fi; }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
S="$T/spool"; D="$S/dispatch"
mkdir -p "$T/bin"
export T S D

# 2026-10-15T21:00:00Z, a :00 slot
H0=1792098000

reset() {
  rm -rf "$S" "$T"/*.log "$T/tmux" "$T/kinds.json" "$T/kinds.rc"
  mkdir -p "$D" "$T/tmux" "$T/bin"
  : >"$T/tmux/windows"
  printf 'SPOOL_AGENT_USER=%s\nSPOOL_BOX_USER=%s\n' "$(id -un)" "$(id -un)" >"$S/box.env"
  printf 'LEASE_ORCH=c-001\nLEASE_MASTER=c-002\nLEASE_FAILOVER=c-003\nLEASE_FLEET=main\nLEASE_ENV=prd\nLEASE_TENANT=t1\n' >"$D/lease.conf"
  echo 900 >"$T/tmux/next"
}

# lane <id> [box]: an agent window and its spool dirs, heartbeat progress at H0
lane() {
  local id="$1" box="${2:-box-a}" n
  n="$(cat "$T/tmux/next")"; echo $(( n + 1 )) >"$T/tmux/next"
  mkdir -p "$S/$id/inbox" "$S/$id/outbox" "$S/$id/archive" "$S/$id/lifetime"
  printf '# Lane brief: the %s task\n' "$id" >"$S/$id/lifetime/brief.md"
  echo "SPL-9$n" >"$S/$id/lifetime/issue"
  progress "$id" "$H0"
  printf '%%%s\t%s@%s some title\n' "$n" "$id" "$box" >>"$T/tmux/windows"
}
# lease <holder> <epoch> / lease_orch <holder> <epoch>: the fleet lease mirrors
lease() { printf '%s %s\n' "$1" "$2" >"$D/lease"; }
lease_orch() { printf '%s %s\n' "$1" "$2" >"$D/lease.orch"; }
progress() { jq -n --arg p "$(date -u -d "@$2" +%FT%TZ)" '{state: "idle", progress_ts: $p, tool: null, api_error: null}' >"$S/$1/heartbeat.json"; }

# tmux: windows "<pane>\t<name>"; new-window appends, kill-window drops
cat >"$T/bin/tmux" <<'EOF'
#!/usr/bin/env bash
W="$T/tmux/windows"; echo "$*" >>"$T/tmux/log"
cmd="$1"; shift
tgt="" name=""
while [ $# -gt 0 ]; do case "$1" in -t) tgt="$2"; shift 2 ;; -n) name="$2"; shift 2 ;; -F) shift 2 ;; -a|-d|-p|-P) shift ;; -S) shift 2 ;; *) shift ;; esac; done
case "$cmd" in
  list-sessions) echo '1 $0' ;;
  list-panes) cat "$W" ;;
  new-window) n="$(cat "$T/tmux/next")"; echo $(( n + 1 )) >"$T/tmux/next"
    printf '%%%s\t%s\n' "$n" "$name" >>"$W"; echo "%$n" ;;
  kill-window) grep -v "^$tgt	" "$W" >"$W.n"; mv "$W.n" "$W" ;;
  capture-pane) if [ -f "$T/tmux/screen.$tgt" ]; then cat "$T/tmux/screen.$tgt"; else printf 'some output\n❯ \n'; fi ;;
esac
EOF
cat >"$T/bin/send" <<'EOF'
#!/usr/bin/env bash
echo "$*" >>"$T/send.log"
EOF
cat >"$T/bin/restart" <<'EOF'
#!/usr/bin/env bash
echo "restart ID=$ID CAUSE=$CAUSE DRY_RUN=$DRY_RUN EV=$WD_EVIDENCE" >>"$T/restart.log"
EOF
# the action under set -E and an ERR trap
# SPL-5154, as dispatch-rotate.tst.sh: the ERR trap records a stray failing
# command (one ERRTRAP line on stderr) and the run goes on; the action runs as
# a plain command, because in a `||` list bash suppresses ERR for the whole
# call. ROTATE_TEST_STRAY=<fn>: <fn> starts with a failing command (red control).
cat >"$T/bin/act" <<'EOF'
#!/usr/bin/env bash
set -E
trap '[[ $BASH_COMMAND == return* ]] || echo "ERRTRAP: $BASH_COMMAND (line $LINENO)" >&2' ERR
do_log() { echo "$*"; }
source "$PROJ_PATH/src/bash/run/spl-gc.func.sh"
if [[ -n "${ROTATE_TEST_STRAY:-}" ]]; then
  eval "stray_$(declare -f "$ROTATE_TEST_STRAY")"
  eval "$ROTATE_TEST_STRAY() { command false; stray_$ROTATE_TEST_STRAY \"\$@\"; }"
fi
do_spl_gc
EOF
# the hub (LANE_HUB_CMD): `fleet-load get` prints $T/kinds.json, exit $T/kinds.rc
cat >"$T/bin/hub" <<'EOF2'
#!/usr/bin/env bash
echo "$*" >>"$T/hub.log"
cat "$T/kinds.json" 2>/dev/null || echo '{"agent_kinds_off":[],"agent_kinds_paused":{}}'
exit "$(cat "$T/kinds.rc" 2>/dev/null || echo 0)"
EOF2
chmod +x "$T/bin/"*

export GC_PROC_ROOT="$T/proc" SPOOL_OWNER_HOP=0 PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$S" SPOOL_BOX_ENV="$S/box.env" SPOOL_TEST=1 LEASE_MACHINE=box-a \
  ROTATE_TMUX="$T/bin/tmux" GC_SEND="$T/bin/send" GC_RESTART_CMD="$T/bin/restart" GC_CLOSE_DELAY=0 \
  LANE_HUB_CMD="$T/bin/hub" GC_START_CHECK_S=0 START_CHECK_POLL=0.1 LANE_QUOTA_CMD=echo LOGIN_STATE_DIR="$T/login"
unset LANE_FLEET LANE_ENV LANE_TENANT LANE_MODE SPOOL_AGENT_ID SPOOL_BOX_TAG MCP_BOT_AGENT_ID TMUX TMUX_PANE GC_VENDOR GC_CONF GC_RUN_ID
# the shipped cnf minus its per-hour lines (section 19 tests those): H0 is 21:00
REAL_CONF="$PROJ_ROOT/cnf/gc/gc.conf"
grep -v 'hours=' "$REAL_CONF" >"$T/base.conf"
export GC_CONF="$T/base.conf"
# gc <cmd> <now> [VAR=value ...]: one action run, its output in $T/out, its exit in rc
gc() { local c="$1" t="$2"; shift 2; rc=0; env GC_CMD="$c" GC_NOW="$t" DRY_RUN="${DRY:-0}" "$@" "$T/bin/act" >"$T/out" 2>&1 || rc=$?; cat "$T/out" >>"$T/all.out"; }
n() { if [ -f "$1" ]; then grep -c -- "${2:-.}" "$1" || true; else echo 0; fi; }
gcwin() { n "$T/tmux/windows" "gc@box-a"; }

# --- 1. the slot's vendor ------------------------------------------------------------
reset
DRY=1 gc start "$H0"; check "1. :00 = claude (cnf slot 00)" 'grep -q "vendor=claude" "$T/out"'
DRY=1 gc start $(( H0 + 1800 )); check "1. :30 = grok (cnf slot 30)" 'grep -q "vendor=grok" "$T/out"'
DRY=1 gc start $(( H0 + 2820 )); check "1. :47 = the :30 slot's grok" 'grep -q "vendor=grok" "$T/out"'
printf 'slot 00 grok\nslot 30 claude\nfallback claude\n' >"$T/swap.conf"
DRY=1 gc start "$H0" GC_CONF="$T/swap.conf"; check "1. a cnf that swaps the slots swaps the vendor" 'grep -q "vendor=grok" "$T/out"'
check "1. a dry start opens nothing" '[ "$(gcwin)" = 0 ]'

# SPL-5154, the red control of this file's ERRTRAP asserts: a stray planted at
# the start of the action leaves an ERRTRAP line, where the old
# `|| exit $?` stub left none
reset; DRY_RUN=1 GC_CMD=start GC_NOW="$H0" ROTATE_TEST_STRAY=do_spl_gc "$T/bin/act" >"$T/out" 2>&1 || true
check "1. control: a planted stray failing command shows as ERRTRAP" 'grep -q "^ERRTRAP: command false" "$T/out"'

# --- 2. counting test + control -----------------------------------------------------
reset; lane c-911
gc start "$H0"; r1=$rc
gc start $(( H0 + 60 )); r2=$rc
check "2. COUNT: two starts in one slot = 1 GC window (rc $r1 $r2)" '[ "$(gcwin)" = 1 ] && [ "$(n "$T/tmux/log" new-window)" = 1 ]'
check "2. the second start SKIPs: the first is alive" 'grep -q "SKIP .* is alive" "$T/out" && grep -q "SKIP" "$D/gc/gc.log"'
gc start $(( H0 + 1440 ))
check "2. a start 24 min later, the GC still alive (< GC_MAX_AGE) = still 1" '[ "$(n "$T/tmux/log" new-window)" = 1 ]'
grep -v "gc@box-a" "$T/tmux/windows" >"$T/w" && mv "$T/w" "$T/tmux/windows"
gc start $(( H0 + 1500 ))
check "2. CONTROL: the GC window gone, the next start opens a 2nd (the count sees 2)" '[ "$(n "$T/tmux/log" new-window)" = 2 ] && [ "$(gcwin)" = 1 ]'

# --- 3. a stale GC --------------------------------------------------------------------
reset; lane c-911
gc start "$H0"; old="$(awk '{print $2}' "$D/gc/run")"
gc start $(( H0 + 1500 ))
check "3. a GC older than GC_MAX_AGE is ended, a new one starts" 'grep -q "kill-window -t $old" "$T/tmux/log" && [ "$(n "$T/tmux/log" new-window)" = 2 ] && [ "$(gcwin)" = 1 ]'
check "3. logged END-STALE" 'grep -q "END-STALE" "$D/gc/gc.log"'

# --- 4. the cron script ---------------------------------------------------------------
rc=0; GC_CRON_MINUTE=17 bash "$PROJ_ROOT/src/bash/scripts/gc-cron.sh" >"$T/cron.out" 2>&1 || rc=$?
check "4. gc-cron.sh: minute 17 is no slot = exit 0, nothing run" '[ "$rc" = 0 ] && [ ! -s "$T/cron.out" ]'
check "4. gc-cron.sh is executable" '[ -x "$PROJ_ROOT/src/bash/scripts/gc-cron.sh" ]'
check "4. the manifest row gc runs gc-cron.sh every minute" 'grep -qE "^gc +\| \* \* \* \* \* +\| src/bash/scripts/gc-cron.sh +\| gc/cron.log" "$PROJ_ROOT/cnf/box-crons/box-crons.manifest"'

# --- 5. the 3-minute cap ---------------------------------------------------------------
reset; lane c-911; lane c-912
gc start "$H0"
gc poke $(( H0 + 10 )) AGENT_ID=c-911 GC_HINT="x"
check "5. poke without begin = refused (exit 4)" '[ "$rc" = 4 ] && grep -q "begin it first" "$T/out"'
gc begin $(( H0 + 10 )) AGENT_ID=c-911
check "5. begin prints the issue and the cap" '[ "$rc" = 0 ] && grep -q "issue: SPL-9" "$T/out" && grep -q "BEGIN c-911: 180s" "$T/out"'
gc poke $(( H0 + 110 )) AGENT_ID=c-911 GC_HINT="run do_check_pre_push_lint, the gate is red on shellcheck"
check "5. poke at +100 s = one note on task gc-c-911" '[ "$rc" = 0 ] && [ "$(n "$T/send.log" "--to c-911 --kind note --task gc-c-911")" = 1 ]'
gc poke $(( H0 + 110 )) AGENT_ID=c-911 GC_HINT="again"
check "5. a 2nd poke in the same pass = refused" '[ "$rc" = 4 ] && [ "$(n "$T/send.log")" = 1 ]'
gc begin $(( H0 + 120 )) AGENT_ID=c-912
gc close-ask $(( H0 + 320 )) AGENT_ID=c-912 GC_WHY="x"
check "5. +200 s on one agent = CAP, refused (exit 4), nothing sent" '[ "$rc" = 4 ] && grep -q "CAP 200s > 180s" "$T/out" && [ "$(n "$T/send.log")" = 1 ]'
gc begin $(( H0 + 330 )) AGENT_ID=c-911
check "5. the agent before is logged with its time, OVER the cap" 'grep -q "END c-912 210s OVER" "$D/gc/gc.log"'
gc poke $(( H0 + 330 )) AGENT_ID=c-912 GC_HINT="x"
check "5. an action on another agent than the one begun = refused" '[ "$rc" = 4 ] && grep -q "the agent begun is c-911" "$T/out"'

# --- 6. restart ----------------------------------------------------------------------
reset; lane c-911; lane c-913
gc start "$H0"
gc begin $(( H0 + 5 )) AGENT_ID=c-911
gc restart $(( H0 + 6 )) AGENT_ID=c-911
check "6. never poked = refused" '[ "$rc" = 4 ] && grep -q "never poked" "$T/out" && [ ! -s "$T/restart.log" ]'
gc poke $(( H0 + 7 )) AGENT_ID=c-911 GC_HINT="h"
gc restart $(( H0 + 8 )) AGENT_ID=c-911
check "6. poked in this pass = refused" '[ "$rc" = 4 ] && grep -q "restart on a later pass" "$T/out" && [ ! -s "$T/restart.log" ]'
grep -v "gc@box-a" "$T/tmux/windows" >"$T/w" && mv "$T/w" "$T/tmux/windows"
gc start $(( H0 + 1800 ))
gc begin $(( H0 + 1805 )) AGENT_ID=c-911
gc restart $(( H0 + 1806 )) AGENT_ID=c-911
sleep 0.3
check "6. poked on an earlier pass, no progress = do_spl_agent_restart CAUSE=gc" '[ "$rc" = 0 ] && grep -q "restart ID=c-911 CAUSE=gc DRY_RUN=0 EV=gc .*no heartbeat progress" "$T/restart.log"'
check "6. the restart path knows the cause gc" 'grep -qE "^ *local ARS_CAUSES=\".* gc\"" "$PROJ_ROOT/src/bash/run/spl-agent-restart.func.sh"'
gc begin $(( H0 + 1810 )) AGENT_ID=c-913
gc poke $(( H0 + 1811 )) AGENT_ID=c-913 GC_HINT="h"
progress c-913 $(( H0 + 2000 ))
gc begin $(( H0 + 3100 )) AGENT_ID=c-913
gc restart $(( H0 + 3101 )) AGENT_ID=c-913
check "6. moved since the poke = no restart (exit 3)" '[ "$rc" = 3 ] && grep -q "MOVED c-913" "$T/out" && [ "$(n "$T/restart.log")" = 1 ]'

# --- 7. role seat, human hold ----------------------------------------------------------
reset; lane c-001; lane c-914
gc start "$H0"
gc begin $(( H0 + 1 )) AGENT_ID=c-001
gc poke $(( H0 + 2 )) AGENT_ID=c-001 GC_HINT="h"
check "7. a role seat is never poked" '[ "$rc" = 4 ] && grep -q "a role seat" "$T/out" && [ "$(n "$T/send.log")" = 0 ]'
echo $(( H0 + 3600 )) >"$S/c-914/.human-hold"
gc begin $(( H0 + 3 )) AGENT_ID=c-914
gc poke $(( H0 + 4 )) AGENT_ID=c-914 GC_HINT="h"
check "7. a human hold is refused" '[ "$rc" = 4 ] && grep -q "human hold" "$T/out" && [ "$(n "$T/send.log")" = 0 ]'

# --- 8. close-ask ----------------------------------------------------------------------
reset; lane c-915
gc start "$H0"
gc begin $(( H0 + 1 )) AGENT_ID=c-915
lease c-002@sat $(( H0 - 30 )); lease_orch c-001@box-c $(( H0 - 20 ))
gc close-ask $(( H0 + 2 )) AGENT_ID=c-915 GC_WHY="ACCEPTED by c-001 at 20:00Z, idle since"
check "8. close-ask = one note to the dispatch lease holder" '[ "$rc" = 0 ] && [ "$(n "$T/send.log" "--to c-002@sat --kind note --task gc-c-915 --body GC")" = 1 ]'
check "8. close-ask = one cc to the orch lease holder" '[ "$(n "$T/send.log" "--to c-001@box-c --kind note --task gc-c-915 --body cc (sent to the dispatch lease holder c-002@sat)")" = 1 ] && [ "$(n "$T/send.log")" = 2 ]'
gc begin $(( H0 + 1800 )) AGENT_ID=c-915
gc close-ask $(( H0 + 1801 )) AGENT_ID=c-915 GC_WHY="again"
check "8. a 2nd close-ask within 24 h = refused" '[ "$rc" = 4 ] && [ "$(n "$T/send.log")" = 2 ]'
reset; lane c-915
gc start "$H0"; gc begin $(( H0 + 1 )) AGENT_ID=c-915
lease c-002@sat $(( H0 - 600 )); lease_orch c-001@box-c $(( H0 - 20 ))
gc close-ask $(( H0 + 2 )) AGENT_ID=c-915 GC_WHY="idle"
check "8. close-ask, stale dispatch lease = one note to the orch holder, no cc twice" '[ "$rc" = 0 ] && [ "$(n "$T/send.log")" = 1 ] && [ "$(n "$T/send.log" "--to c-001@box-c --kind note --task gc-c-915 .*sent to the orch lease holder c-001@box-c")" = 1 ]'

# --- 9. done ---------------------------------------------------------------------------
reset; lane c-916
gc start "$H0"; gp="$(awk '{print $2}' "$D/gc/run")"
gc "done" $(( H0 + 300 )) GC_SUMMARY="1 agents: 1 working"
check "9. done, no dispatch lease = one summary to the orch seat c-001@box-a, saying so" '[ "$rc" = 0 ] && [ "$(n "$T/send.log")" = 1 ] && [ "$(n "$T/send.log" "--to c-001@box-a --kind note --task gc-box-a .*1 agents: 1 working -- no dispatch lease: sent to the orch lease holder c-001@box-a")" = 1 ] && grep -q "DONE .* to c-001@box-a: 1 agents: 1 working" "$D/gc/gc.log" && grep -q "REPORT-TO no dispatch lease" "$D/gc/gc.log"'
check "9. done closes the GC window" 'grep -q "kill-window -t $gp" "$T/tmux/log" && [ "$(gcwin)" = 0 ]'

# --- 10. scan --------------------------------------------------------------------------
reset; lane c-917; lane c-918; lane c-919 box-b
printf '{"v":1,"from":"c-001","to":"c-918","kind":"result","body":"ACCEPTED - thanks"}\n' >"$S/c-918/archive/m1.json"
gc scan $(( H0 + 60 ))
check "10. scan lists this box's agents only" '[ "$rc" = 0 ] && grep -q "^== c-917@box-a " "$T/out" && grep -q "^== c-918@box-a " "$T/out" && ! grep -q "c-919" "$T/out" && grep -q "agents=2" "$T/out"'
check "10. an ACCEPTED lane is hinted done" 'grep -q "^== c-918@box-a .*hint=accepted" "$T/out" && grep -q "^== c-917@box-a .*hint=working" "$T/out"'
gc scan $(( H0 + 1000 ))
check "10. silent past GC_SILENT_AGE is hinted silent" 'grep -q "^== c-917@box-a .*hint=silent" "$T/out"'

# --- 11. the report goes to the dispatch lease holder, read at send time --------------
# (owner HUM-10, form 84d604dd: the 10-13 night every sat summary went to a fixed
# c-001 on a limit dialog). summary <now>: one done run, a fresh send.log.
summary() { rm -f "$T/send.log"; gc "done" "$1" GC_SUMMARY="2 agents: 2 working" "${@:2}"; }
reset; lane c-916; gc start "$H0"
lease c-002@box-a $(( H0 - 30 ))
summary $(( H0 + 10 ))
check "11. holder on this box = sent there, qualified, nothing to c-001" '[ "$rc" = 0 ] && [ "$(n "$T/send.log")" = 1 ] && [ "$(n "$T/send.log" "--to c-002@box-a --kind note --task gc-box-a")" = 1 ] && ! grep -q -- "-- " "$T/send.log"'
lease c-002@sat $(( H0 - 30 ))
summary $(( H0 + 10 )); s_new="$(cat "$T/send.log")"
check "11. holder c-002@sat on the other box = the qualified id" '[ "$(n "$T/send.log" "--to c-002@sat --kind note --task gc-box-a")" = 1 ] && [ "$(n "$T/send.log")" = 1 ]'
lease c-003 $(( H0 - 30 ))
summary $(( H0 + 10 ))
check "11. a bare-id lease (no fleet) = this box qualifies it" '[ "$(n "$T/send.log" "--to c-003@box-a --kind note")" = 1 ]'
lease c-002@sat $(( H0 - 400 )); lease_orch c-001@sat $(( H0 - 20 ))
summary $(( H0 + 10 ))
check "11. stale lease (410 s > 180 s) = the orch lease holder, said in the line" '[ "$(n "$T/send.log")" = 1 ] && [ "$(n "$T/send.log" "--to c-001@sat --kind note --task gc-box-a .* -- dispatch lease c-002@sat 410s old > 180s: sent to the orch lease holder c-001@sat")" = 1 ]'
check "11. the fallback is logged" 'grep -q "REPORT-TO dispatch lease c-002@sat 410s old > 180s: sent to the orch lease holder c-001@sat" "$D/gc/gc.log"'
lease_orch c-001@sat $(( H0 - 900 ))
summary $(( H0 + 10 ))
check "11. stale lease and stale lease.orch = lease.conf LEASE_ORCH at this box" '[ "$(n "$T/send.log" "--to c-001@box-a --kind note .*orch lease holder c-001@box-a")" = 1 ]'
lease none@unreachable $(( H0 - 5 ))
summary $(( H0 + 10 ))
check "11. none@unreachable = no holder: the fallback" '[ "$(n "$T/send.log" "--to c-001@box-a .*dispatch lease none@unreachable")" = 1 ]'
lease c-002@sat $(( H0 - 30 ))
summary $(( H0 + 10 )) GC_REPORT_TO=c-009
check "11. GC_REPORT_TO set = that id, no fallback text" '[ "$(n "$T/send.log" "--to c-009 --kind note")" = 1 ] && [ "$(n "$T/send.log")" = 1 ]'
# CONTROL: the old fixed addressee (role seat 001, GC_REPORT_TO=c-001) fails the
# holder check above on the same lease
summary $(( H0 + 10 )) GC_REPORT_TO=c-001
check "11. CONTROL: a fixed c-001 does not reach the holder c-002@sat (the new run did)" '[ "$(n "$T/send.log" "--to c-002@sat")" = 0 ] && grep -q -- "--to c-002@sat" <<<"$s_new"'
# read at SEND time: the holder moves between two sends of one pass
reset; lane c-915; gc start "$H0"; gc begin $(( H0 + 1 )) AGENT_ID=c-915
lease c-002@sat $(( H0 - 30 )); lease_orch c-002@sat $(( H0 - 30 ))
gc close-ask $(( H0 + 2 )) AGENT_ID=c-915 GC_WHY="idle"
lease c-003@box-c $(( H0 + 100 ))
gc "done" $(( H0 + 120 )) GC_SUMMARY="1 agents: 1 close asked"
check "11. holder = orch holder: no cc; the holder moved: done follows it" '[ "$(n "$T/send.log")" = 2 ] && [ "$(n "$T/send.log" "--to c-002@sat --kind note --task gc-c-915")" = 1 ] && [ "$(n "$T/send.log" "--to c-003@box-c --kind note --task gc-box-a")" = 1 ]'

# --- 12. the session command -----------------------------------------------------------
printf '#!/bin/sh\n' >"$T/bin/claude"; chmod +x "$T/bin/claude"
out="$(SPOOL_VENDOR_CLIS_CMD="echo claude" CLAUDE_BIN="$T/bin/claude" GROK_BIN="$T/none/grok" GC_SESSION_PRINT=1 bash "$PROJ_ROOT/src/bash/features/gc/gc-session.sh" grok claude 20261013T2100Z-gc-box-a "$T" 2>&1)"
check "12. grok missing = the cnf fallback claude, bypass flags" 'grep -q "no grok CLI on this box" <<<"$out" && grep -q "$T/bin/claude.* --dangerously-skip-permissions" <<<"$out"'
out2="$(SPOOL_VENDOR_CLIS_CMD="echo claude,grok" CLAUDE_BIN=claude GROK_BIN=grok GC_SESSION_PRINT=1 bash "$PROJ_ROOT/src/bash/features/gc/gc-session.sh" claude grok 20261013T2200Z-gc-box-a "$T" 2>&1)"
check "12. a bare-name CLAUDE_BIN on the agent PATH starts claude (sat 22:00Z)" '! grep -q "no claude CLI" <<<"$out2" && grep -q "'"'"'claude'"'"' --name" <<<"$out2"'
out3="$(SPOOL_VENDOR_CLIS_CMD="echo mistral" CLAUDE_BIN=claude GROK_BIN=grok GC_SESSION_PRINT=1 timeout 1 bash "$PROJ_ROOT/src/bash/features/gc/gc-session.sh" claude grok 20261013T2200Z-gc-box-a "$T" 2>&1)"
check "12. neither CLI on the agent PATH = no GC this slot" 'grep -q "no grok CLI either" <<<"$out3"'
printf 'env:\n  box:\n    agent_model:\n      default: {agy: "gem-pinned-high", claude: ""}\n' >"$T/model-cnf.yaml"
out4="$(SPOOL_VENDOR_CLIS_CMD="echo agy,claude" AGY_BIN=agy CLAUDE_BIN=claude SPOOL_AGENT_MODEL_CNF="$T/model-cnf.yaml" GC_SESSION_PRINT=1 bash "$PROJ_ROOT/src/bash/features/gc/gc-session.sh" agy claude 20261216T2130Z-gc-box-a "$T" 2>&1)"
check "12. agy starts on the cnf model, not the CLI default (SPL-8132)" 'grep -q "'"'"'agy'"'"' .*--model '"'"'gem-pinned-high'"'"' --prompt-interactive" <<<"$out4"'
out5="$(SPOOL_VENDOR_CLIS_CMD="echo agy,claude" AGY_BIN=agy CLAUDE_BIN=claude SPOOL_AGENT_MODEL_CNF="$T/model-cnf.yaml" GC_SESSION_PRINT=1 bash "$PROJ_ROOT/src/bash/features/gc/gc-session.sh" claude agy 20261216T2100Z-gc-box-a "$T" 2>&1)"
check "12. CONTROL: a vendor the cnf names no model for gets no --model" '! grep -q -- "--model" <<<"$out5" && grep -q "'"'"'claude'"'"' --name" <<<"$out5"'
check "12. the session reads the fixed prompt file" 'grep -q "features/gc/gc-prompt.md" <<<"$out" && [ -s "$PROJ_ROOT/src/bash/features/gc/gc-prompt.md" ]'
check "12. the prompt judges a permission mode from the process args, never a pane footer (SPL-7566)" 'grep -q "permission mode is judged only from its process args" "$PROJ_ROOT/src/bash/features/gc/gc-prompt.md" && grep -q "is never evidence" "$PROJ_ROOT/src/bash/features/gc/gc-prompt.md"'
check "12. no ERR trap fired in any run" '! grep -q ERRTRAP "$T/all.out"'

# --- 13. agy: progress unknown, and the live pane ---------------------------------------
noprog() { jq -n '{state: "idle", progress_ts: null, tool: null, api_error: null}' >"$S/$1/heartbeat.json"; }
pane_of() { awk -F'\t' -v i="$1" 'index($2, i "@") == 1 {p = $1} END {print p}' "$T/tmux/windows"; }
# pass2 <id>...: poke each on pass 1, a new pass 30 min later; then restart <id> at +3100
pass2() {
  local id
  gc start "$H0"
  for id in "$@"; do gc begin $(( H0 + 5 )) AGENT_ID="$id"; gc poke $(( H0 + 6 )) AGENT_ID="$id" GC_HINT="h"; done
  grep -v "gc@box-a" "$T/tmux/windows" >"$T/w" && mv "$T/w" "$T/tmux/windows"
  gc start $(( H0 + 1800 ))
}
rs() { rm -f "$T/restart.log"; gc begin $(( H0 + 3100 )) AGENT_ID="$1"; gc restart $(( H0 + 3101 )) AGENT_ID="$1"; sleep 0.3; }
reset; lane a-921; lane a-922; lane a-923; noprog a-921; noprog a-922; noprog a-923
pass2 a-921 a-922 a-923
check "13. the poke recorded progress - and the pane's screen" 'grep -qE "^[0-9]+ - .* %[0-9]+:[0-9a-f]{12}$" "$D/gc/a-921.poked"'
printf 'agy: reading the brief\n> \n' >"$T/tmux/screen.$(pane_of a-921)"
rs a-921
check "13. agy, progress -, the pane changed since the poke = MOVED, no restart (exit 3)" '[ "$rc" = 3 ] && grep -q "MOVED a-921: progress unknown (-), the pane changed" "$T/out" && [ ! -s "$T/restart.log" ]'
echo '{}' >"$S/a-923/outbox/m1.json"; touch -d "@$(( H0 + 600 ))" "$S/a-923/outbox/m1.json"
rs a-923
check "13. agy, progress -, a post since the poke = MOVED, no restart" '[ "$rc" = 3 ] && grep -q "MOVED a-923: .*outbox/m1.json is newer" "$T/out" && [ ! -s "$T/restart.log" ]'
rs a-922
check "13. agy truly frozen (pane, spool unchanged) = restart CAUSE=gc, saying progress unknown" '[ "$rc" = 0 ] && grep -q "restart ID=a-922 CAUSE=gc DRY_RUN=0 EV=gc .*progress unknown (-); pane %[0-9]*:[0-9a-f]* and spool unchanged since" "$T/restart.log"'
# the stale pane: a-925's kept old pane %801 (bash, the retire banner) listed
# first, the live agy in %802 under a shell
reset
mkdir -p "$S/a-925/inbox" "$S/a-925/outbox" "$S/a-925/archive" "$S/a-925/lifetime" "$T/proc"
rm -rf "$T/proc/"*
for r in "7001 (bash) S 1" "7002 (bash) S 1" "7003 (node) S 7002" "7004 (bash) S 1"; do mkdir -p "$T/proc/${r%% *}"; echo "$r 0 0" >"$T/proc/${r%% *}/stat"; done
printf 'SPOOL_AGENT_ID=a-925\0' >"$T/proc/7003/environ"; printf 'HOME=/x\0' >"$T/proc/7001/environ" ; printf 'HOME=/x\0' >"$T/proc/7002/environ"
printf '%%801\ta-925@box-a ! -2057Z-retiring\t7001\n%%802\ta-925@box-a sdlc round review\t7002\n' >>"$T/tmux/windows"
printf 'Kept after the close\n$ \n' >"$T/tmux/screen.%801"; printf 'agy: working on round 7\n> \n' >"$T/tmux/screen.%802"
noprog a-925
gc scan $(( H0 + 60 ))
check "13. two panes for one id: scan judges the live harness pane %802, once" 'grep -q "^== a-925@box-a pane=%802 " "$T/out" && grep -q "working on round 7" "$T/out" && ! grep -q "Kept after the close" "$T/out" && grep -q "agents=1" "$T/out"'
gc begin $(( H0 + 61 )) AGENT_ID=a-925
check "13. begin captures the live pane, not the kept one" 'grep -q "working on round 7" "$T/out" && ! grep -q "Kept after the close" "$T/out"'
rm -f "$T/proc/7003/environ"
gc scan $(( H0 + 62 ))
check "13. no live harness proven = the first pane (today's pick)" 'grep -q "^== a-925@box-a pane=%801 " "$T/out"'
check "13. no ERR trap fired" '! grep -q ERRTRAP "$T/all.out"'

# --- 14. the start check: a vendor stopped on a limit dialog ---------------------------
limit_screen() { printf '  ┃  You hit your weekly limit.\n  ┃  1 (○) Buy more credits\n  ┃  2 (○) Try Again\n' >"$T/tmux/screen.$1"; }
reset; limit_screen %900
gc start $(( H0 + 1800 ))
check "14. grok on its weekly limit (%900) = that window ended, claude in a new one, claude in the run file" '[ "$rc" = 0 ] && grep -q "kill-window -t %900" "$T/tmux/log" && [ "$(gcwin)" = 1 ] && [ "$(n "$T/tmux/log" new-window)" = 2 ] && [ "$(awk "{print \$2, \$3}" "$D/gc/run")" = "%901 claude" ]'
check "14. one FALLBACK line names the dialog, START names claude" '[ "$(n "$D/gc/gc.log" "FALLBACK 20261015T2130Z-gc-box-a grok -> claude: grok weekly limit")" = 1 ] && grep -q "START 20261015T2130Z-gc-box-a claude %901" "$D/gc/gc.log"'
check "14. the fallback session is started as claude" 'grep -q "new-window .*gc-session.sh'"'"' '"'"'claude'"'"' '"'"'claude'"'"'" "$T/tmux/log"'
reset; limit_screen %900; printf 'Usage limit reached · resets 4pm\n' >"$T/tmux/screen.%901"
gc start $(( H0 + 1800 ))
check "14. the fallback on a dialog too = FAIL, both windows ended, no third start (exit 1)" '[ "$rc" = 1 ] && [ "$(n "$T/tmux/log" new-window)" = 2 ] && [ "$(gcwin)" = 0 ] && grep -q "FAIL 20261015T2130Z-gc-box-a: the fallback claude stopped on usage limit" "$D/gc/gc.log" && [ ! -s "$D/gc/run" ]'
reset
s0=$SECONDS; gc start $(( H0 + 1800 )) GC_START_CHECK_S=1
check "14. no input box within the wait = the window kept, as today (one start, grok)" '[ "$rc" = 0 ] && [ "$(n "$T/tmux/log" new-window)" = 1 ] && [ "$(awk "{print \$3}" "$D/gc/run")" = grok ] && ! grep -q FALLBACK "$D/gc/gc.log" && (( SECONDS - s0 < 5 ))'
# --- 15. close-ask: a landed claim is checked (SPL-3270) ---------------------------------
R="$T/repo"; rm -rf "$R" "$T/origin.git"
gq() { git -C "$R" -c user.name=t -c user.email=t@example.com "$@" >/dev/null 2>&1; }
git init -q --bare "$T/origin.git" && git init -q -b master "$R"
gq remote add origin "$T/origin.git"; gq commit --allow-empty -m on-master; gq push -q origin master
gq switch -q -c side; gq commit --allow-empty -m side-only; gq push -q origin side; gq switch -q master
on="$(git -C "$R" rev-parse --short=9 master)"; side="$(git -C "$R" rev-parse --short=9 side)"
close15() {
  reset; lane c-917; gc start "$H0"; gc begin $(( H0 + 1 )) AGENT_ID=c-917
  lease c-002@sat $(( H0 - 30 )); lease_orch c-002@sat $(( H0 - 20 ))
  gc close-ask $(( H0 + 2 )) AGENT_ID=c-917 GC_REPO="$R" GC_WHY="$1"
}
close15 "PASS on $on, $on is on master"
check "15. a sha on origin/master = sent" '[ "$rc" = 0 ] && [ "$(n "$T/send.log" "--task gc-c-917")" = 1 ]'
close15 "PASS on $side, $side is on master"
check "15. a sha on a side branch only = refused, nothing sent" '[ "$rc" = 4 ] && [ "$(n "$T/send.log")" = 0 ] && grep -q "REFUSED close-ask c-917: GC_WHY says $side landed, but it is not on origin/master" "$D/gc/gc.log"'
close15 "landed, see msg e211ca41"
check "15. an 8-hex msg id that is no commit = sent" '[ "$rc" = 0 ] && [ "$(n "$T/send.log" "--task gc-c-917")" = 1 ]'
close15 "landed, ACCEPTED by c-001 at 20:00Z"
check "15. a landed claim with no sha = sent" '[ "$rc" = 0 ] && [ "$(n "$T/send.log" "--task gc-c-917")" = 1 ]'

# --- 16. the prompt row's dim suggestion is not typed input (SPL-3371) -------------------
# capture-pane -e wraps Claude Code's grey suggestion in ESC[2m..ESC[0m; on 10-25 the
# GC read c-157's ghost "/exit-clean" as typed and asked for a close.
reset; lane c-918; p16="$(pane_of c-918)"
printf 'working on it\n\e[39m❯\xc2\xa0\e[2m/exit-clean \e[0m\n' >"$T/tmux/screen.$p16"
gc begin $(( H0 + 1 )) AGENT_ID=c-918
check "16. begin: a dim suggestion on the prompt row is dropped, the row and the text above stay" 'grep -q "^❯" "$T/out" && grep -q "working on it" "$T/out" && ! grep -q "exit-clean" "$T/out" && ! grep -q $'"'"'\e'"'"' "$T/out"'
gc scan $(( H0 + 2 ))
check "16. scan: the same pane prints no /exit-clean" 'grep -q "^   | ❯" "$T/out" && ! grep -q "exit-clean" "$T/out"'
printf 'working on it\n\e[39m❯\xc2\xa0\e[38;5;231m/exit-clean \e[39m\n' >"$T/tmux/screen.$p16"
gc begin $(( H0 + 3 )) AGENT_ID=c-918
check "16. CONTROL: the same text typed (not dim) is kept, its colour codes stripped" 'grep -q "^❯.*/exit-clean $" "$T/out" && ! grep -q $'"'"'\e'"'"' "$T/out"'

# --- 17. the instance agent kinds (SPL-5241) ---------------------------------------------
kinds() { printf '%s\n' "$1" >"$T/kinds.json"; }
started() { [ "$rc" = 0 ] && [ "$(n "$T/tmux/log" new-window)" = 1 ] && [ "$(awk '{print $3}' "$D/gc/run")" = "$1" ]; }
reset; kinds '{"agent_kinds_off":["grok","qwen"],"agent_kinds_paused":{}}'
gc start $(( H0 + 1800 ))
check "17. grok off: the :30 slot starts claude, one window, claude in the run file" 'started claude && grep -q "new-window .*gc-session.sh'"'"' '"'"'claude'"'"' '"'"'claude'"'"'" "$T/tmux/log"'
check "17. grok off: one FALLBACK line names the setting, START names claude, no grok START" '[ "$(n "$D/gc/gc.log" "FALLBACK 20261015T2130Z-gc-box-a grok -> claude: grok off in the prd instance settings")" = 1 ] && grep -q "START 20261015T2130Z-gc-box-a claude" "$D/gc/gc.log" && ! grep -q "START .* grok" "$D/gc/gc.log"'
check "17. the read is the hub fleet-load get" '[ "$(n "$T/hub.log" "^fleet-load get$")" = 1 ]'
reset; kinds '{"agent_kinds_off":[],"agent_kinds_paused":{"grok":{"until":"2026-11-20T00:00:00Z","reason":"usage limit","box":"sat"}}}'
gc start $(( H0 + 1800 ))
check "17. grok paused = claude" 'started claude && grep -q "FALLBACK .* grok -> claude: grok paused in the prd instance settings until 2026-11-20T00:00:00Z" "$D/gc/gc.log"'
# spec 192 row L5 (rdb 0341): a pause counts on the box it names only (R8);
# the legacy agent_kinds_paused is read only from a hub without the new field
reset; kinds '{"agent_kinds_off":[],"agent_kinds_paused":{"grok":{"until":"2026-11-20T00:00:00Z","reason":"x","box":"sat"}},"agent_kind_box_pauses":{"grok":{"sat":{"until":"2026-11-20T00:00:00Z","reason":"logged out","box":"sat"}}}}'
gc start $(( H0 + 1800 )) LANE_DESK_BOX=sat
check "17. L5: grok paused on this box = claude" 'started claude && grep -q "FALLBACK .* grok -> claude: grok paused on box sat in the prd instance settings until 2026-11-20T00:00:00Z" "$D/gc/gc.log"'
reset; kinds '{"agent_kinds_off":[],"agent_kinds_paused":{"grok":{"until":"2026-11-20T00:00:00Z","reason":"x","box":"sat"}},"agent_kind_box_pauses":{"grok":{"sat":{"until":"2026-11-20T00:00:00Z","reason":"logged out","box":"sat"}}}}'
gc start $(( H0 + 1800 )) LANE_DESK_BOX=box-a
check "17. L5 (R8): grok paused on sat only = grok here on box-a, no FALLBACK" 'started grok && ! grep -q FALLBACK "$D/gc/gc.log"'
reset; kinds '{"agent_kinds_off":[],"agent_kinds_paused":{},"agent_kind_box_pauses":{"grok":"junk"}}'
gc start $(( H0 + 1800 ))
check "17. L5: a junk agent_kind_box_pauses = claude, never grok" 'started claude && grep -q "FALLBACK .* grok -> claude: the agent kinds setting was not read" "$D/gc/gc.log"'
reset; echo 1 >"$T/kinds.rc"; kinds 'Error: hub unreachable'
gc start $(( H0 + 1800 ))
check "17. a failed hub read = claude, never grok" 'started claude && grep -q "FALLBACK .* grok -> claude: the agent kinds setting was not read (the hub did not answer it: Error: hub unreachable)" "$D/gc/gc.log"'
reset; kinds '{"fleet":"main"}'
gc start $(( H0 + 1800 ))
check "17. an answer with no agent_kinds_off = claude" 'started claude && grep -q "FALLBACK .* grok -> claude: the agent kinds setting was not read" "$D/gc/gc.log"'
reset; kinds '{"agent_kinds_off":[],"agent_kinds_paused":["grok"]}'
gc start $(( H0 + 1800 ))
check "17. a junk agent_kinds_paused (an array) = claude, never grok (R7 W1)" 'started claude && grep -q "FALLBACK .* grok -> claude: the agent kinds setting was not read" "$D/gc/gc.log"'
reset; kinds '{"agent_kinds_off":[],"agent_kinds_paused":{"grok":"junk"}}'
gc start $(( H0 + 1800 ))
check "17. a paused entry jq cannot read = claude, never grok" 'started claude && grep -q "FALLBACK .* grok -> claude: the agent kinds setting was not read (jq: " "$D/gc/gc.log"'
reset; sed -i '/^LEASE_ENV=/d' "$D/lease.conf"
gc start $(( H0 + 1800 )) LANE_HUB_CMD=
check "17. no hub client (no LEASE_ENV, the real init) = claude, the hub not called (R7 W2)" 'started claude && grep -q "FALLBACK .* grok -> claude: the agent kinds setting was not read (no hub client: .*LANE_ENV" "$D/gc/gc.log" && [ "$(n "$T/hub.log")" = 0 ]'
reset; sed -i '/^LEASE_FLEET=/d' "$D/lease.conf"
gc start $(( H0 + 1800 ))
check "17. no fleet in lease.conf = claude, the hub not called" 'started claude && grep -q "FALLBACK .* grok -> claude: .*no fleet" "$D/gc/gc.log" && [ "$(n "$T/hub.log")" = 0 ]'
reset; kinds '{"agent_kinds_off":["grok"],"agent_kinds_paused":{}}'
DRY=1 gc start $(( H0 + 1800 ))
check "17. a dry start says FALLBACK and plans claude, logs nothing, opens nothing" 'grep -q "^FALLBACK .* grok -> claude: grok off" "$T/out" && grep -q "vendor=claude" "$T/out" && [ ! -s "$D/gc/gc.log" ] && [ "$(gcwin)" = 0 ]'
reset; kinds '{"agent_kinds_off":["qwen"],"agent_kinds_paused":{"agy":{"until":"2026-11-20T00:00:00Z","reason":"x","box":"sat"}}}'
gc start $(( H0 + 1800 ))
check "17. CONTROL: grok on (qwen off, agy paused) = grok as today, no FALLBACK" 'started grok && ! grep -q FALLBACK "$D/gc/gc.log" && [ "$(n "$T/hub.log")" = 1 ]'
reset; kinds '{"agent_kinds_off":["grok"],"agent_kinds_paused":{}}'
gc start "$H0"
check "17. COUNT: the :00 claude slot (the fallback) reads nothing from the hub" 'started claude && [ "$(n "$T/hub.log")" = 0 ] && ! grep -q FALLBACK "$D/gc/gc.log"'

# --- 20. the weekly hold (SPL-6929) -------------------------------------------------
# grok's mark as the GC reads it: spl_box_quota_max on the shipped cnf (SPL-7432:
# a literal 95 here went red when the cnf moved grok to 90)
GM="$(unset BOX_QUOTA_WEEKLY_MAX_PCT BOX_QUOTA_WEEKLY_MAX_PCT_GROK; source "$PROJ_ROOT/lib/bash/funcs/spl-box-quota.func.sh"; spl_box_quota_max "$(dirname "$PROJ_ROOT")/csi-spl-cnf/csi-spl/all.env.yaml" grok)"
check "20. grok's mark read from the shipped cnf is a whole % in 2..99 (got: $GM)" '[[ "$GM" =~ ^[0-9]+$ ]] && (( GM >= 2 && GM <= 99 ))'
GO=$(( GM + 1 )) GU=$(( GM - 1 ))
reset; gc start $(( H0 + 1800 )) LANE_QUOTA_CMD="echo grok:$GO,claude:10"
check "20. grok $GO% >= its $GM% mark: the :30 slot starts claude, one FALLBACK line names the reading" 'started claude && [ "$(n "$D/gc/gc.log" "FALLBACK 20261015T2130Z-gc-box-a grok -> claude: grok weekly $GO% >= $GM% on this box")" = 1 ] && ! grep -q "START .* grok" "$D/gc/gc.log"'
reset; gc start $(( H0 + 1800 )) LANE_QUOTA_CMD="echo grok:$GM"
check "20. grok at its mark ($GM%) = claude" 'started claude && grep -q "FALLBACK .* grok -> claude: grok weekly $GM% >= $GM%" "$D/gc/gc.log"'
reset; gc start $(( H0 + 1800 )) LANE_QUOTA_CMD="echo grok:$GU,claude:99"
check "20. CONTROL: grok $GU% (claude 99%) = grok, no FALLBACK" 'started grok && ! grep -q FALLBACK "$D/gc/gc.log"'
reset; gc start $(( H0 + 1800 ))
check "20. no grok reading = grok as today, no FALLBACK" 'started grok && ! grep -q FALLBACK "$D/gc/gc.log"'
reset; gc start $(( H0 + 1800 )) LANE_QUOTA_CMD="echo grok:99@1000"
check "20. a reading whose reset passed = unknown = grok, no FALLBACK" 'started grok && ! grep -q FALLBACK "$D/gc/gc.log"'
reset; kinds '{"agent_kinds_off":["grok"],"agent_kinds_paused":{}}'
gc start $(( H0 + 1800 )) LANE_QUOTA_CMD="echo grok:99"
check "20. grok off and over: one FALLBACK line, the setting named (read first)" '[ "$(n "$D/gc/gc.log" FALLBACK)" = 1 ] && grep -q "FALLBACK .* grok -> claude: grok off" "$D/gc/gc.log"'
reset; DRY=1 gc start $(( H0 + 1800 )) LANE_QUOTA_CMD="echo grok:99"
check "20. a dry start says FALLBACK and plans claude, logs nothing" 'grep -q "^FALLBACK .* grok -> claude: grok weekly 99%" "$T/out" && grep -q "vendor=claude" "$T/out" && [ ! -s "$D/gc/gc.log" ]'
reset; gc start "$H0" LANE_QUOTA_CMD="echo claude:99"
check "20. the :00 claude slot (the fallback) is never held off" 'started claude && ! grep -q FALLBACK "$D/gc/gc.log"'

# --- 18. one id on two boxes; seats idle by design (SPL-5317) ------------------------
# 11-11 (c-001 notes 28c3ecec, ec624c33, b55741ab, n=1 each): one box's GC
# poked its own c-507 about a FAIL relayed to c-507@sat, told the owner's
# pane seat c-004 it looked stuck, and asked to close the standing c-981.
sent() { n "$T/send.log" "${1:-.}"; }
reset; lane c-507; gc start "$H0"
gc begin $(( H0 + 1 )) AGENT_ID=c-507@sat
check "18. begin c-507@sat on box-a (its own c-507 lives here) = refused (exit 4)" '[ "$rc" = 4 ] && grep -q "REFUSED begin c-507@sat: a seat of box sat, not of this box box-a (c-507@box-a here is a different seat, not touched)" "$D/gc/gc.log"'
gc poke $(( H0 + 2 )) AGENT_ID=c-507@sat GC_HINT="a-336@box-b waits on your fix"
check "18. poke c-507@sat on box-a = refused, nothing sent to the local c-507" '[ "$rc" = 4 ] && [ "$(sent)" = 0 ] && [ ! -f "$D/gc/c-507.poked" ]'
gc begin $(( H0 + 3 )) AGENT_ID=c-507
gc poke $(( H0 + 4 )) AGENT_ID=c-507 GC_HINT="a-336 waits on your fix for the agy FAIL"
check "18. a GC_HINT naming a bare id (a-336) = refused, nothing sent" '[ "$rc" = 4 ] && [ "$(sent)" = 0 ] && grep -q "GC_HINT names a-336 with no box" "$T/out"'
gc poke $(( H0 + 5 )) AGENT_ID=c-507 GC_HINT="a-336@box-b waits on c-507@sat for the agy FAIL"
check "18. a GC_HINT about c-507@sat while poking c-507 here = refused, both named" '[ "$rc" = 4 ] && [ "$(sent)" = 0 ] && grep -q "REFUSED poke c-507@box-a: GC_HINT is about c-507@sat, a seat of another box" "$D/gc/gc.log"'
gc poke $(( H0 + 6 )) AGENT_ID=c-507@box-a GC_HINT="a-336@box-a waits on your fix (c-507@box-a)"
check "18. CONTROL: all qualified to this box = one note, the body and the log name c-507@box-a" '[ "$rc" = 0 ] && [ "$(sent "--to c-507 --kind note --task gc-c-507 --body GC (box-a, .*) to c-507@box-a: you look stuck")" = 1 ] && grep -q "POKE c-507@box-a: " "$D/gc/gc.log"'
# the owner pane seat: c-004's brief line, verbatim
reset; lane c-004; lane c-920; gc start "$H0"
printf '# Seat brief: a channel topic - the owner'"'"'s investigation seat\n\n## Rules\n- Do not post in the topic unless the owner tells you to in your pane.\n' >"$S/c-004/lifetime/brief.md"
gc scan $(( H0 + 1000 ))
check "18. scan: the pane seat silent 1000 s is idle by design, not silent; a plain lane is silent" 'grep -q "^== c-004@box-a .*hint=idle by design: an owner pane seat, not stuck, scan only (Do not post in the topic unless the owner tells you to in your pane)" "$T/out" && grep -q "^== c-920@box-a .*hint=silent" "$T/out"'
gc begin $(( H0 + 1001 )) AGENT_ID=c-004
gc poke $(( H0 + 1002 )) AGENT_ID=c-004 GC_HINT="post your 3 open questions to the topic as a blocker"; r1=$rc
gc restart $(( H0 + 1003 )) AGENT_ID=c-004; r2=$rc
gc close-ask $(( H0 + 1004 )) AGENT_ID=c-004 GC_WHY="idle"; r3=$rc
check "18. the pane seat: poke, restart, close-ask refused (exit 4 x3), nothing sent" '[ "$r1$r2$r3" = 444 ] && [ "$(sent)" = 0 ] && [ "$(n "$D/gc/gc.log" "REFUSED .* c-004@box-a: an owner pane seat, idle by design")" = 3 ]'
gc begin $(( H0 + 1005 )) AGENT_ID=c-920
gc poke $(( H0 + 1006 )) AGENT_ID=c-920 GC_HINT="the gate is red: run do_check_pre_push_lint"
check "18. CONTROL: the plain silent lane next to it is poked" '[ "$rc" = 0 ] && [ "$(sent "--to c-920 ")" = 1 ]'
# standing seats: c-981's heading, a "Standing seat: stay up" line, lifetime/standing
standing18() {  # <id> <brief text> [file]: ACCEPTED, begin, close-ask
  lane "$1"; printf '%b' "$2" >"$S/$1/lifetime/brief.md"; [ -z "${3:-}" ] || : >"$S/$1/lifetime/standing"
  printf '{"v":1,"from":"c-001","to":"%s","kind":"result","body":"ACCEPTED - thanks"}\n' "$1" >"$S/$1/archive/m1.json"
  gc begin $(( H0 + 2000 )) AGENT_ID="$1"; gc close-ask $(( H0 + 2001 )) AGENT_ID="$1" GC_WHY="ACCEPTED by c-001@box-a, idle since"
}
reset; gc start "$H0"; lease c-002@sat $(( H0 + 1970 )); lease_orch c-002@sat $(( H0 + 1970 ))
standing18 c-981 '# Seat brief: a wf-12 topic 0956269e - rebase the wf-12 branch, then stay as the topic seat (standing seat, claude, runs ON box-b)\n'; r1=$rc
standing18 c-982 '# Lane brief: reviewer\n\nReport per answered post. Standing seat: stay up; exit only on ACCEPTED.\n'; r2=$rc
standing18 c-983 '# Lane brief: the c-983 task\n' file; r3=$rc
check "18. a standing seat (heading / stay-up line / lifetime/standing) with ACCEPTED = no close-ask (exit 4 x3), nothing sent" '[ "$r1$r2$r3" = 444 ] && [ "$(sent)" = 0 ] && [ "$(n "$D/gc/gc.log" "REFUSED close-ask c-98[123]@box-a: a standing seat is never done")" = 3 ]'
gc scan $(( H0 + 2002 ))
check "18. scan: the standing seat with ACCEPTED is hinted never done, not accepted" 'grep -q "^== c-981@box-a .*hint=standing seat, never done" "$T/out" && ! grep -q "^== c-981@box-a .*hint=accepted" "$T/out"'
standing18 c-984 '# Lane brief: row 3, review by the round standing reviewer c-285@sat\n'
check "18. CONTROL: a plain lane with ACCEPTED (its brief names another standing reviewer) = close-ask sent" '[ "$rc" = 0 ] && [ "$(sent "--task gc-c-984")" = 1 ]'
standing18 c-985 '# Lane brief: a GC bug\n\nIts brief makes c-981 a STANDING seat ("Standing seat: stay up"). A standing seat is never done.\n'
check "18. CONTROL: a lane whose brief quotes another seat's \"Standing seat: stay up\" = close-ask sent" '[ "$rc" = 0 ] && [ "$(sent "--task gc-c-985")" = 1 ]'
# N1 (R7 c-781 f2578445): a title or heading that only NAMES a standing seat
# is a lane. Verbatim from 3 lane briefs (the reviewer of this fix among them).
standing18 c-986 '# Lane brief: bug - the watchdog S1 restarts an idle standing seat whose plan line is a monitor wait (one small task, claude)\n'; r1=$rc
standing18 c-987 '# Lane brief: SPL-5317 R7 code review of a1f1e8706 (the GC never pokes a same-id seat of another box, nor an owner pane seat; no close-ask for a standing seat)\n'; r2=$rc
standing18 c-988 '# Lane brief: a CI caps test races the hub log\n\n## The red (diagnosed by the standing CI seat c-296@box-b, msg c6175e5e)\n'; r3=$rc
check "18. CONTROL: lanes whose title or a heading only names a standing seat = close-ask sent (x3)" '[ "$r1$r2$r3" = 000 ] && [ "$(sent "--task gc-c-98[678]")" = 3 ]'
standing18 c-989 '# Brief: the standing CI-refactor seat - one measured CI change per round (claude, complex_coding, CI only)\n'
check "18. a \"# Brief: the standing ... seat\" title = no close-ask (exit 4)" '[ "$rc" = 4 ] && [ "$(sent "--task gc-c-989")" = 0 ]'
# SPL-5577: one rule with the lane rotation and the watchdog (spl_seat_standing):
# a bare "# Seat brief" heading, no "(standing seat" in it, is standing too.
# Red control (origin/master 163f10dc8): close-ask sent.
standing18 c-990 '# Seat brief: acme #ops topic 0123abcd - answer the posts in this one topic (claude)\n'
check "18. a bare \"# Seat brief\" heading = no close-ask (exit 4), the heading named" '[ "$rc" = 4 ] && [ "$(sent "--task gc-c-990")" = 0 ] && grep -q "REFUSED close-ask c-990@box-a: a standing seat is never done.*# Seat brief: acme" "$D/gc/gc.log"'
# N3: the box tag (SPOOL_BOX_TAG) differs from the machine (ROTATE_BOX); a
# qualified <id>@<machine> is this box for begin and poke, the body names the tag.
reset; lane c-507; gc start "$H0" SPOOL_BOX_TAG=tag-a
gc begin $(( H0 + 1 )) SPOOL_BOX_TAG=tag-a AGENT_ID=c-507@box-a
check "18. tag != machine: begin c-507@box-a (the machine) = begun (exit 0)" '[ "$rc" = 0 ] && grep -q "^BEGIN c-507:" "$T/out"'
gc poke $(( H0 + 2 )) SPOOL_BOX_TAG=tag-a AGENT_ID=c-507@box-a GC_HINT="a-336@box-a waits on c-507@tag-a"
check "18. tag != machine: poke c-507@box-a, GC_HINT naming the tag and the machine = one note to c-507@tag-a" '[ "$rc" = 0 ] && [ "$(sent "--to c-507 --kind note --task gc-c-507 --body GC (tag-a, .*) to c-507@tag-a: you look stuck")" = 1 ]'
gc poke $(( H0 + 3 )) SPOOL_BOX_TAG=tag-a AGENT_ID=c-507@box-b GC_HINT="x"
check "18. tag != machine: poke c-507@box-b = refused (exit 4), no second note" '[ "$rc" = 4 ] && [ "$(sent)" = 1 ]'
check "18. no ERR trap fired" '! grep -q ERRTRAP "$T/all.out"'

check "14. no ERR trap fired" '! grep -q ERRTRAP "$T/all.out"'

# --- 19. a slot per box and hour (SPL-5600) ----------------------------------------
# at <HH:MM>: 2026-10-14 at that UTC time; v19 <tag> <HH:MM> [VAR=value ...]: a dry start's vendor
at() { date -u -d "2026-10-14T$1:00Z" +%s; }
v19() { local b="$1" t="$2"; shift 2; DRY=1 gc start "$(at "$t")" SPOOL_BOX_TAG="$b" GC_CONF="$REAL_CONF" "$@"; sed -n 's/^PLAN start .* vendor=\([a-z]*\) .*/\1/p' "$T/out"; }
reset
got=""; for h in 03 09 15 21; do got="$got $(v19 box-b "$h:30")"; done
check "19. the shipped cnf: box-b (the <pc box>) at 03/09/15/21:30 = agy x4 (got:$got)" '[ "$got" = " agy agy agy agy" ]'
got="$(v19 box-b 04:30) $(v19 box-b 20:30) $(v19 box-b 03:00) $(v19 box-b 03:47)"
check "19. the shipped cnf: box-b 04:30 and 20:30 = grok, 03:00 = claude, 03:47 = the 03:30 agy (got: $got)" '[ "$got" = "grok grok claude agy" ]'
got="$(v19 sat 03:30) $(v19 sat 21:30) $(v19 sat 04:30) $(v19 sat 03:00)"
check "19. the shipped cnf: sat 03:30 and 21:30 = grok, 04:30 = grok, 03:00 = claude, as before (got: $got)" '[ "$got" = "grok grok grok claude" ]'
kinds '{"agent_kinds_off":["agy"],"agent_kinds_paused":{}}'
got="$(v19 box-b 09:30)"
check "19. agy off = the cnf fallback claude, a FALLBACK line names agy" '[ "$got" = claude ] && grep -q "^FALLBACK .*-gc-box-b agy -> claude: agy off" "$T/out"'
rm -f "$T/kinds.json"
printf 'slot 00 claude\nslot 30 grok\nslot 30 agy box=box-b hours=03\nfallback claude\n' >"$T/box.conf"
got="$(v19 box-b 03:30 GC_CONF="$T/box.conf") $(v19 sat 03:30 GC_CONF="$T/box.conf") $(v19 box-b 04:30 GC_CONF="$T/box.conf")"
check "19. box=box-b hours=03: box-b 03:30 = agy, sat 03:30 = grok (CONTROL: the box filter), box-b 04:30 = grok (got: $got)" '[ "$got" = "agy grok grok" ]'
printf 'slot 30 agy box=box-b,box-c hours=03\nslot 30 claude hours=03\nslot 30 grok\nslot 00 claude\n' >"$T/order.conf"
got="$(v19 box-c 03:30 GC_CONF="$T/order.conf") $(v19 sat 03:30 GC_CONF="$T/order.conf") $(v19 sat 05:30 GC_CONF="$T/order.conf")"
check "19. the most specific line wins whatever the order: box-c agy, sat claude (hours only beats bare), sat 05:30 grok (got: $got)" '[ "$got" = "agy claude grok" ]'
printf 'slot 00 claude\nslot 30 grok # a trailing comment\nfallback claude\n' >"$T/old.conf"
got="$(v19 box-b 03:30 GC_CONF="$T/old.conf") $(v19 sat 21:00 GC_CONF="$T/old.conf")"
check "19. an old-format cnf (a trailing comment too): every box, every hour, as before (got: $got)" '[ "$got" = "grok claude" ]'
DRY=1 gc status "$H0" GC_CONF="$REAL_CONF"
check "19. status lists the per-hour slots" 'grep -q "slots: .*30 agy - 03,09,15,21;30 grok sat 03,09,15,21;" "$T/out"'
for junk in 'hours=24' 'hours=3' 'hours=03,' 'hours=' 'box=' 'box=Box_B' 'colour=red' 'hours=03 hours=04' 'box=sat box=box-b'; do
  printf 'slot 00 claude\nslot 30 agy %s\nfallback claude\n' "$junk" >"$T/junk.conf"
  DRY=1 gc start "$(at 03:30)" GC_CONF="$T/junk.conf"
  check "19. junk '$junk' = refused, the line named, nothing planned" '[ "$rc" != 0 ] && grep -qF "FATAL $T/junk.conf line 2 (slot 30 agy $junk): \"" "$T/out" && ! grep -q "^PLAN" "$T/out"'
done
check "19. no ERR trap fired" '! grep -q ERRTRAP "$T/all.out"'

# --- 21. a lander that waits for the holder's RELEASE (SPL-9426) ---------------------
# 12-24 (msg 0a5eb208, n=1): a GC pass told a frozen lander to rebase and land.
FREEZE21='LAND FREEZE (dispatch holder): prepare and test only. NO push to master before a RELEASE message from the current dispatch lease holder. This brief and the GO are NOT a RELEASE.'
# land21 <id>: a lander lane, its brief frozen at H0; msg21 <id> <from> <epoch> <body> [box dir]
land21() { lane "$1"; printf '# Lane brief: LAND SPL-1 (auto lander)\n\n%s\n' "$FREEZE21" >"$S/$1/lifetime/brief.md"; touch -d "@$H0" "$S/$1/lifetime/brief.md"; }
msg21() { jq -n --arg f "$2" --arg to "$1" --arg ts "$(date -u -d "@$3" +%FT%TZ)" --arg b "$4" '{v: 1, ts: $ts, from: $f, to: $to, kind: "note", task_id: "025068a7", body: $b}' >"$S/$1/${5:-archive}/m$(ls "$S/$1/archive" "$S/$1/inbox" | wc -l).json"; }
# steps21 <id>: begin, poke, a restart 1300 s later, close-ask; their exits in r21
steps21() {
  gc begin $(( H0 + 2000 )) AGENT_ID="$1"; gc poke $(( H0 + 2001 )) AGENT_ID="$1" GC_HINT="rebase and land"; r21=$rc
  gc begin $(( H0 + 3300 )) AGENT_ID="$1"; gc restart $(( H0 + 3301 )) AGENT_ID="$1"; r21="$r21$rc"
  gc close-ask $(( H0 + 3302 )) AGENT_ID="$1" GC_WHY="idle since its PREPARED"; r21="$r21$rc"
}
reset; gc start "$H0"; lease c-002@sat $(( H0 + 3300 )); lease_orch c-002@sat $(( H0 + 3300 ))
land21 c-931
msg21 c-931 c-003@sat $(( H0 + 60 )) 'c-003@sat (dispatch holder), on 5d0407ed: PREPARED received. HOLD, no RELEASE yet.'
msg21 c-931 c-003@sat $(( H0 + 61 )) 'c-003@sat, dispatch holder: RELEASE ORDER changed in one place.' inbox
msg21 c-931 c-001 $(( H0 + 62 )) 'RELEASE GO SPL-1: c-001@box-a, valid once the holder releases you.'
msg21 c-931 c-498 $(( H0 + 63 )) 'RELEASE SPL-1 is what I wait for too.'
msg21 c-931 c-002@sat $(( H0 - 60 )) 'RELEASE SPL-1 (c-002@sat, dispatch holder): an earlier landing.'
echo '{"torn' >"$S/c-931/archive/torn-RELEASE.json"
gc scan $(( H0 + 1000 ))
check "21. scan: frozen, not released, silent 1000 s = waits for its turn, not silent" 'grep -q "^== c-931@box-a .*hint=waits for its turn: .*(LAND FREEZE (dispatch holder)" "$T/out"'
steps21 c-931
check "21. frozen, not released: poke, restart, close-ask refused (exits $r21), nothing sent or restarted" '[ "$r21" = 444 ] && [ "$(sent)" = 0 ] && [ ! -f "$T/restart.log" ] && [ "$(n "$D/gc/gc.log" "REFUSED .* c-931@box-a: waits for its turn")" = 3 ]'
# released and idle: each real wording of the holders (12-24..25) = today's steps
i=940
for b in 'RELEASE SPL-1, by c-003@sat, dispatch holder. Land it now.' 'RELEASE, c-003@sat, dispatch holder: SPL-1 lands now.' \
  'c-003@sat, dispatch holder: RELEASE SPL-1. You are the only one landing.' 'c-003@sat (dispatch holder): RELEASE. Priority 1 changes land side by side.'; do
  i=$(( i + 1 )); land21 "c-$i"; msg21 "c-$i" c-003@sat $(( H0 + 100 )) "$b"
  gc scan $(( H0 + 1000 )); check "21. CONTROL: released (\"${b:0:44}\") and idle = silent" 'grep -q "^== c-$i@box-a .*hint=silent" "$T/out"'
done
: >"$T/send.log"; steps21 c-941; for _ in $(seq 50); do [ -s "$T/restart.log" ] && break; sleep 0.1; done
check "21. CONTROL: released and idle = poked, restarted, close asked, as today (exits $r21)" '[ "$r21" = 000 ] && [ "$(sent "--to c-941 ")" = 1 ] && grep -q "restart ID=c-941 CAUSE=gc" "$T/restart.log" && [ "$(sent "looks done and idle")" = 1 ]'
lane c-950; printf '# Lane brief: a bug\n\nIts brief says "LAND FREEZE ... WAIT for RELEASE".\n' >"$S/c-950/lifetime/brief.md"
gc scan $(( H0 + 1000 )); : >"$T/send.log"; cp "$T/out" "$T/scan21"; steps21 c-950
check "21. CONTROL: no line starting LAND FREEZE (one quoted mid-line) = silent, all three steps as today (exits $r21)" 'grep -q "^== c-950@box-a .*hint=silent" "$T/scan21" && [ "$r21" = 000 ] && [ "$(sent "--to c-950 ")" = 1 ]'
check "21. the GC prompt says a lander that waits for its turn is not stuck" 'tr "\n" " " <"$PROJ_ROOT/src/bash/features/gc/gc-prompt.md" | grep -q "hint=waits for its turn"'
check "21. no ERR trap fired" '! grep -q ERRTRAP "$T/all.out"'

# --- 22. a registered seat with no window (SPL-7744) ----------------------------------
# reg <row id> [file]: a registry row, no window
reg() { printf '%s\tclaude\t%%9\t%s\t20261211T1800Z\n' "$1" "$T" >>"$S/${2:-registry.tsv}"; mkdir -p "$S/${1%@*}/lifetime"; }
reset; gc start "$H0"
reg c-645; reg c-646; reg c-647@box-b; reg c-648 registry.retired.tsv; reg c-649@box-a
printf 'class=refactor\nlabel=work window refactor\nheld_at=%s\nopens_at=%s\ntries=0\n' "$H0" $(( H0 + 3600 )) >"$S/c-646/lifetime/work-window-held"
for i in c-645 c-649; do
  gc restart $(( H0 + 60 )) AGENT_ID="$i"
  check "22. $i registered here, no window = exit 3, the refusal names the identity restore" '[ "$rc" = 3 ] && grep -q "^NONE $i: registered on this box.*no window.*IDENTITY_RESTORE_IDS=$i DRY_RUN=0 ./run -a do_spl_agent_identity_restore" "$T/out" && ! grep -q "not an agent of this box" "$T/out" && grep -q "NONE restart $i: registered on this box" "$D/gc/gc.log"'
done
gc restart $(( H0 + 60 )) AGENT_ID=c-646
check "22. held by its work window = exit 3, wait for the open edge, no restore command" '[ "$rc" = 3 ] && grep -q "^NONE c-646: registered on this box.*held by its work window refactor.*restored at 2026-10-15T22:00Z" "$T/out" && ! grep -q "IDENTITY_RESTORE_IDS" "$T/out"'
for i in c-999 c-647 c-648; do
  gc restart $(( H0 + 60 )) AGENT_ID="$i"
  check "22. CONTROL: $i (no row / a row of box-b / retired) = not an agent of this box, exit 3" '[ "$rc" = 3 ] && grep -q "^NONE $i: not an agent of this box" "$T/out"'
done
check "22. nothing restarted, no ERR trap fired" '[ ! -s "$T/restart.log" ] && ! grep -q ERRTRAP "$T/all.out"'

echo "---"
if [ "$fails" -eq 0 ]; then echo "gc-agent: all checks passed"; exit 0; fi
echo "gc-agent: $fails check(s) failed"; exit 1
