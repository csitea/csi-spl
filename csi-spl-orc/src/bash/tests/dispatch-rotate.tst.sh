#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the hourly dispatcher rotation (spec 060 section 4.3, CLE-77940):
#          do_spl_dispatch_rotate on spl-rotate-lib.func.sh, the hold in
#          spl_lease_agent_able, and do_spl_dispatch_rotate_install_cron, in a
#          sandbox. Nothing real is touched: processes live in a fake /proc
#          (LEASE_PROC_ROOT), tmux is a stub keeping panes in a file, the spawn
#          starts a fake claude that runs ONLY its seed's ACK-COMMAND line
#          (T-NO-MODEL), ./run, spool-send, kill and the identity map are
#          stubs. The action runs under ./run's `set -E` + ERR trap.
#   1. dry run: PLAN lines, nothing written, held, renamed or spawned
#   2. gates: disabled (env, rotate.conf), standby with young seats (FR-044), young, stalled
#      (FR-022), duplicate, locked, orch rotation in flight (FR-051)
#   3. T-DISP-HAPPY: HOLD (the lease names F while every M process is held,
#      T-DISP-ONE-HOLDER), the fresh M seeded + an inbox task (FR-026), ack =
#      outbox result (FR-041), /exit-clean, RELEASE (the lease back on M),
#      then REFRESH F the same way, DONE; lease.conf untouched (I8); no
#      message lost (T-MSG-IN-FLIGHT)
#   4. T-DISP-ACK-FAIL: the fresh M closed, the OLD M keeps the role and the
#      lease, the hold removed, ALERT = ask + owner DM
#   5. a failed F refresh keeps the old F, M stays fresh
#   6. T-DISP-HEAL: a missing dispatcher -> do_spl_dispatch_setup, nothing else
#   7. T-DISP-ACK-SOURCE: an ack from the old pid / a wrong rid -> exit 3
#   8. T-DISP-HOLD-STALE: the hold gate, and a hold older than
#      ROTATE_HOLD_MAX ignored with one WARN (FR-023, FR-024); a hold whose
#      rotation is dead (written before the boot, its pid gone) removed at
#      once. Control: a live rotation's hold still holds
#   9. resume (FR-003) and abort (FR-091); SPL-1837: a GATE left by a gone
#      run = ABORT STALE, hold removed, no FAIL/alert, a new rotation;
#      control: its run alive = SKIP
#  10. T-CRON: :15 and :45 (SPL-4795; ROTATE_CRON_EVERY=60 = :15 only),
#      idempotent, check, CRON_REMOVE=1; the heal line every 3 min off both
#      rotation minutes, the cron script's --heal (then ROTATE_CMD=age)
#  11. ROTATE_CMD=heal: dead -> healed (rotate.log, no rotation), alive or on
#      a usage-limit pane -> untouched, back within the confirm window ->
#      untouched, two at once -> one heal, gates (in flight, ROTATE_HEAL=0)
#      2 + 11, SPL-9702: an orch QUIESCE state older than the box's btime
#      holds neither the gate nor the heal; controls: a fresh one does
#  12. RELEASE with the fleet lease on another machine -> SKIP standby, DONE,
#      no alert, no resume; on this machine a wrong holder still FAILs and
#      the alert names the new pid (20261006T1315Z-master on sat)
#  13. the fresh M dies during the F refresh -> DONE FAIL, the orchestrator
#      told NOT healthy, never "holds the dispatch lease" (20261007T0915Z)
#  14. the fresh M parked on a "Settings Warning" dialog -> FAIL SPAWN at
#      once naming it (not after the ack wait), the old M keeps the role,
#      ALERT; nothing typed into the dialog (20261007T1715Z-failover).
#      Control: the same rotation on a plain screen is not failed at SPAWN
#  14b. SPL-6615: the fresh M on 'auth/login' in the shared-credential
#      refresh gap (wiped, expiresAt 0): restored and probing ok -> dropped,
#      ONE respawn, DONE OK, no ask; still wiped -> FAIL SPAWN + ask, one
#      spawn. Control: an hour-old live credential -> no gap, FAIL at once
#  15. a seat with an open FAIL alert (lifetime/alerts.open) whose rotation
#      acks: the ask closed + one "recovered at <ts> by rotation <rid>, now
#      pid <pid>" line on the ask's thread, the file gone. Control: no open
#      alert -> no ask close, no line. SPL-1890: ask close exit 3 (closed
#      first by the orchestrator) = RECOVERED OK "already closed"; control:
#      any other exit = FAIL with its code
#  16. the seed's workspace list is the live pinned desks at write time, not
#      the stale list the brief was rendered with (dsk-b missed, 2026-10-10):
#      test and other-box desks left out; a desk pinned after a rotation is in
#      the next seed with no code change. Control: no pinned desk -> the
#      brief's own list stays
#  17. T-ROLE-VENDOR: ROTATE_ROLE_VENDOR=grok (env or rotate.conf) = grok in
#      the SPAWN plan of the master and the failover; empty = today's lines;
#      no grok CLI (lane-mix) or a lease that counts only claude = claude, the
#      reason named; grok M and F ack from their first prompt and hold the
#      seats; a grok M with no ack: the old claude M keeps the role and lease
#  27. SPL-4795 (owner 2026-11-04, the 30-min rule): a standby box refreshes
#      each seat at least ROTATE_DISPATCH_MIN_AGE old under its own id and
#      vendor: no hold, no lease write, lease.conf and handoff.d/next.md kept;
#      a busy seat is rotated after the grace (QUIESCE WAIT busy-rotated).
#      Controls: a dry run plans both and moves nothing; young seats = GATE
#      SKIP standby ... no seat due
#  28. SPL-4795: ROTATE_CMD=age prints one SEAT line per seat; past 30 min +
#      grace = OLD, rc 3, ONE note per stale set (not a flood); young = OK,
#      rc 0, marks cleared; a dead seat = DOWN. Controls: the dry run sends no
#      note; a rotation in flight = AGE WAIT, no note
#  29. SPL-4795: a standby refresh asks the guard (spl_disp_vendor): grok seats
#      due and the guard says claude = c-002 / c-003 via the standby swap's
#      seat switch, the lease file unchanged (box 1 2026-11-04 13:46Z: g-002
#      respawned as grok onto its weekly limit). Control: the guard gives grok =
#      g-002 refreshed in place
#  26. SPL-3395: ROTATE_ROLE_VENDOR=agy = agy in the SPAWN plan of the master
#      and the failover (lane-mix asked with an agy=100 specs_and_docs row);
#      agy on its limit (lane-mix) or a lease that counts only claude = claude,
#      the reason named; agy M and F ack from their first prompt, M holds the
#      lease; the same run with no ROTATE_ROLE_VENDOR = claude
#  18. T-ROLE-ID-FOLLOWS-VENDOR (SPL-1685): knob on, grok seats: c-002 ->
#      g-002 and c-003 -> g-003 through the real role-seat-switch.sh;
#      lease.conf names g-002 / g-003, the lease comes back to g-002, the old
#      ids link to the live dirs (a message sent to c-002 lands in g-002's
#      inbox), the seed reads the c-00N brief as g-00N; back to claude: g-002
#      -> c-002 reads c-002's brief; a grok M with no ack: lease.conf, the
#      hold and the dirs back to c-002, the old M keeps the lease
#  19. T-STANDBY-SWAP (SPL-1777): the dispatch lease on another machine and
#      g-002's vendor out (watchdog S2 kind=limit): g-002 -> c-002 by the
#      guard's vendor, g-003 (healthy) untouched, the lease file unchanged, no
#      hold, release, refresh or lease note; the same through the heal cron.
#      Controls: a dry run plans it and moves nothing; the guard picking the
#      dead vendor again = no replacement, the reason logged; a verdict older
#      than the seat's process, or a healthy seat = GATE SKIP standby
#      SPL-1869: claude seats under ROTATE_ROLE_VENDOR=claude, one on its
#      limit = the grok standby; control: ROTATE_GROK_STANDBY=0 = no swap
#      SPL-8390: a claude seat on "Login expired" (S2 kind=login) past
#      login-check's grace, or one the watchdog asked a human for, with no
#      ROTATE_ROLE_VENDOR = the grok standby (a claude successor opens on the
#      same login); controls: a young episode or none = no swap; grok unable =
#      no replacement, both reasons named; the grok seat's 30-min refresh
#      keeps grok while claude cannot act
#  20. SPL-1837: a run inside the master or the failover pane re-runs itself
#      detached (setsid), both locks let go first, no hold; a detached run
#      still inside refuses (no loop); control: a run outside rotates
#  21. SPL-1890: a failover on a fresh watchdog HIT = GATE SKIP failover not
#      able, no hold, no spawn, no ask/DM, one orchestrator note (not twice);
#      the dry run shows it. Controls: an old HIT or an OK verdict rotates
#  22. SPL-2555: spl_rotate_grok_out judges the NEWEST grok verdict across
#      seats: g-178 on its limit 3 days ago, g-002 clean 1 h ago = grok not
#      out. Controls: the newest across seats a limit = out; one seat alone
#      on its limit = out; a tie (same second) with a limit = out
#  23. SPL-2899 (B): the fleet lease moves to another box during HOLD = HOLD
#      SKIP standby, no ask, no resume. Control: it stays here = FAIL HOLD
#  24. SPL-2899 (C): a fresh fleet.dispatch.hub-down = GATE SKIP hub-down, no
#      hold, no ask. Control: a marker older than LEASE_STALE rotates
#  25. SPL-2899 (F): a grok master, the lease kept on an able claude failover
#      = RELEASE SKIP vendor rank, DONE, no ask. Controls: the failover not
#      able, or no better vendor = RELEASE FAIL + ask
#  31. SPL-5684: a standby box with a fresh fleet.dispatch.hub-down = GATE SKIP
#      hub-down, no STANDBY OK refresh. Control: a marker 600 s old refreshes
#  32. SPL-6616: the fleet CAS lands after ROTATE_PROMOTE_WAIT, a pass newer
#      than the hold still running = HOLD WAIT fleet pass slow, HOLD OK, no
#      ask. Controls: that pass over, lease on M = FAIL + ask before the 2x
#      cap; stamps older than the hold = FAIL at the cap. The lease on F once
#      the hold is gone = FAIL without "M keeps acting"
#  33. SPL-7073: a standby refresh whose master spawn stops on claude's usage
#      limit menu records it (lane-rotate/limit.claude): the failover logs
#      STANDBY SKIP, no spawn, no second ask. Controls: a spent record names
#      nothing and goes; a Settings Warning records nothing, F is refreshed
#  34. SPL-8642: a brief rendered with a stale orchestrator (a-900): the seed
#      names the live one (lease.orch holder, <ID>@<box> on another box, else
#      LEASE_ORCH) and sends reports --to orchestrator. Control: a brief that
#      names the live orchestrator is kept
#  35. SPL-10288: the cost of this file: the bash and small tools one rotation
#      starts, and the naps of real seconds, are counted, never timed
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
S="$T/spool"; D="$S/dispatch"
mkdir -p "$T/bin" "$T/proc" "$T/tmux" "$D/briefs" "$T/hold" "$T/mem"
TCK="$(getconf CLK_TCK)"; UP=100000
echo "$UP.00 0.00" >"$T/proc/uptime"
printf 'SPOOL_AGENT_USER=%s\nSPOOL_BOX_USER=%s\n' "$(id -un)" "$(id -un)" >"$S/box.env"
CONF=$'LEASE_MASTER=c-902\nLEASE_FAILOVER=c-903\nLEASE_ORCH=c-900\nLEASE_ENV=prd\nLEASE_TENANT=t1\nASKS_OWNER=HUM-10'
for id in c-902 c-903; do echo "brief of $id: read your inbox" >"$D/briefs/brief-dispatcher-$id.md"; done

# --- stubs --------------------------------------------------------------------
# proc <pid> <id> <age-s> [comm]: a fake claude (or comm) carrying SPOOL_AGENT_ID=<id>
cat >"$T/bin/proc" <<'EOF'
#!/usr/bin/env bash
d="$T/proc/$1"; mkdir -p "$d"; echo "${4:-claude}" >"$d/comm"
printf 'SPOOL_AGENT_ID=%s\0' "$2" >"$d/environ"
echo "$1 (claude) S 1 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 $(( (UP - $3) * TCK ))" >"$d/stat"
printf 'Uid:\t%s\t%s\n' "$EUID" "$EUID" >"$d/status"
EOF
# tmux: panes in $T/tmux/panes as "<pane>\t<pid>\t<session>\t<name>". A
# capture with -e also draws the CLI input box (typed.<pane>; C-c empties it),
# which the RETIRE reads back before Enter (CLE-77951, orch-rotate case 11).
cat >"$T/bin/tmux" <<'EOF'
#!/usr/bin/env bash
P="$T/tmux/panes"; L="$T/tmux/log"
cmd="$1"; shift
tgt="" lit=0 esc=0 args=()
while [ $# -gt 0 ]; do case "$1" in -t) tgt="$2"; shift 2 ;; -l) lit=1; shift ;; -a|-p|-J) shift ;; -e) esc=1; shift ;; -F|-S) shift 2 ;; *) args+=("$1"); shift ;; esac; done
# row: the pane's line in R (pane pid session name), 1 when there is none
row() { while IFS=$'\t' read -ra R; do [ "${R[0]}" = "$tgt" ] && return 0; done <"$P"; return 1; }
case "$cmd" in
  list-panes) while IFS=$'\t' read -ra R; do echo "${R[1]} ${R[0]}"; done <"$P" ;;
  display-message) row || exit 1
    case "${args[0]}" in *window_name*) echo "${R[3]}" ;; *session_id*) echo "${R[2]}" ;; *pane_id*) echo "$tgt" ;; esac ;;
  capture-pane) row || exit 1
    # hook.armed (armed by the lane-mix stub): runs once at the next capture, a verdict filed mid-run;
    # under bash -eu, so any failing line is a hook failure in hook-fail.log (SPL-5043 N2)
    if [ -f "$T/tmux/hook.armed" ]; then mv "$T/tmux/hook.armed" "$T/tmux/hook.ran"
      bash -eu "$T/tmux/hook.ran" || echo "HOOK FAIL tmux/hook exit $?" >>"$T/hook-fail.log"; fi
    if [ -f "$T/tmux/screen.$tgt" ]; then cat "$T/tmux/screen.$tgt"; else printf 'routed the t1 post\n❯ \n'; fi
    if [ "$esc" = 1 ]; then typed=""; [ -f "$T/tmux/typed.$tgt" ] && IFS= read -rd '' typed <"$T/tmux/typed.$tgt"
      printf '────────\n❯ %s\n────────\n' "$typed"; fi ;;
  rename-window) awk -F'\t' -v OFS='\t' -v p="$tgt" -v n="${args[0]}" '$1 == p {$4 = n} {print}' "$P" >"$P.new" && mv "$P.new" "$P"
    echo "rename $tgt ${args[0]}" >>"$L" ;;
  send-keys) k="${args[0]}"; echo "keys $tgt $k" >>"$L"
    if [ "$lit" = 1 ]; then printf '%s' "$k" >>"$T/tmux/typed.$tgt"
    elif [ "$k" = C-u ] || [ "$k" = C-c ]; then : >"$T/tmux/typed.$tgt"
    elif [ "$k" = Enter ]; then
      if grep -q '^/exit' "$T/tmux/typed.$tgt" 2>/dev/null && [ ! -f "$T/tmux/stubborn.$tgt" ]; then row; rm -rf "$T/proc/${R[1]:?no pane $tgt}"; fi
      : >"$T/tmux/typed.$tgt"
    fi ;;
  kill-window) awk -F'\t' -v p="$tgt" '$1 != p' "$P" >"$P.new" && mv "$P.new" "$P"; echo "kill $tgt" >>"$L" ;;
  *) echo "tmux stub: $cmd" >&2; exit 1 ;;
esac
EOF
# spawn-window.sh <kind> <ID> <workdir> <seed> <slug> -> "<ID> <pane>"; the fake
# claude runs ONLY the seed's ACK-COMMAND line (no model: T-NO-MODEL)
cat >"$T/bin/spawn" <<'EOF'
#!/usr/bin/env bash
id="$2"; n="${id##*-}"; pid=$(( 2000 + 10#$n )); pane="%2$n"
echo "spawn $* SPAWN_REUSE_ID=${SPAWN_REUSE_ID:-}" >>"$T/spawn.log"
# the head of the first prompt (spawn-core SPAWN_PROMPT_HEAD_FILE), as passed
[ -n "${SPAWN_PROMPT_HEAD_FILE:-}" ] && cp "$SPAWN_PROMPT_HEAD_FILE" "$T/head.$id"
mode="$(cat "$T/spawn.mode.$id" 2>/dev/null || echo ok)"
[ "$mode" = nopane ] && { echo "spawn-window: no pane"; exit 4; }
printf '%s\t%s\t$0\t%s@box\n' "$pane" "$pid" "$id" >>"$T/tmux/panes"
[ "$mode" = nostart ] || "$T/bin/proc" "$pid" "$id" 0 "$1"
# spawn.kills.<id> "<pid> <lease>": that pid dies and the lease moves as this
# spawn runs (20261007T0915Z: the fresh master's window closed mid-refresh)
if [ -f "$T/spawn.kills.$id" ]; then read -r kp kl <"$T/spawn.kills.$id"; rm -rf "$T/proc/$kp"; echo "$kl $(date +%s)" >"$SPOOL_ROOT/dispatch/lease"; fi
echo '{"v":1,"msg_id":"m9","ts":"2026-10-02T05:16:00Z","from":"HUM-10","to":"c-902","kind":"msg","task_id":"y","body":"mid-rotation"}' >"$SPOOL_ROOT/c-902/inbox/m9.json"
am="$(cat "$T/ack.mode.$id" 2>/dev/null || echo yes)"
[ "$am" = held ] && touch "$T/ack.pending.$id"  # the clock of act stands still until the case removes it (7)
if [ "$am" = yes ]; then
  # a claude reads its seed; any other vendor ONLY its first prompt (the head)
  src="$4"; [ "$1" = claude ] || src="$T/head.$id"
  rid="$(grep '^ACK-COMMAND:' "$src" | grep -oE 'ROTATE_ID=[0-9A-Za-z-]+' | cut -d= -f2)"
  touch "$T/ack.pending.$id"
  ( ROTATE_CMD=ack ROTATE_ID="$rid" ROTATE_CALLER_PID="$pid" "$T/bin/act" >>"$T/ack.out" 2>&1; rm -f "$T/ack.pending.$id" ) >/dev/null 2>&1 &
fi
echo "$id $pane"
EOF
# ./run: the ask book, the lane map, the alert legs, the heal setup
cat >"$T/bin/run" <<'EOF'
#!/usr/bin/env bash
a="$2"
echo "$a ASK_KIND=${ASK_KIND:-} ASK_FROM=${ASK_FROM:-} ASK_TOPIC=${ASK_TOPIC:-} DESK_TO=${DESK_TO:-} DISPATCH_MASTER=${DISPATCH_MASTER:-} ASK_SUMMARY=${ASK_SUMMARY:-}" >>"$T/run.log"
echo "$a ASK_ID=${ASK_ID:-} ASK_STATE=${ASK_STATE:-} DESK_TASK=${DESK_TASK:-} DESK_KIND=${DESK_KIND:-} BODY=${ASK_REASON:-}${DESK_BODY:-}" >>"$T/run2.log"
case "$a" in
  do_spl_asks_open) echo '{"asks":[]}' ;;
  do_spl_lane_map) echo '{"lanes":[]}' ;;
  # SETUP_HOLD=1: setup.in once inside (the heal holds the lock), then wait for setup.go (SPL-5043 N3)
  do_spl_dispatch_setup) if [ "${SETUP_HOLD:-0}" = 1 ]; then touch "$T/setup.in"; "$T/bin/waitfor" "$T/setup.go"; fi
    [ -d "$T/proc/203" ] || "$T/bin/proc" 203 c-903 0 ;;
  do_spl_ask_put) exit "$(cat "$T/askput.rc" 2>/dev/null || echo 0)" ;;
  do_spl_desk_reply|do_spl_fleet_notice) exit 0 ;;
  do_spl_ask_close) exit "$(cat "$T/askclose.rc" 2>/dev/null || echo 0)" ;;
  do_spl_lane_mix) echo "LANE_MIX_KIND=${LANE_MIX_KIND:-} LANE_MIX_SPLIT_KIND=${LANE_MIX_SPLIT_KIND:-}" >>"$T/mix.log"
    [ -f "$T/tmux/hook" ] && mv "$T/tmux/hook" "$T/tmux/hook.armed"
    # mix.then: the answer of every call after the first (a lane-mix that changes its mind)
    if [[ -e "$T/mix.then" && -e "$T/mix.asked" ]]; then cat "$T/mix.then"; else : >"$T/mix.asked"; cat "$T/mix.out" 2>/dev/null; fi ;;
  *) exit 1 ;;
esac
EOF
# spool-send.sh: the v:1 object into <to>/inbox and <from>/outbox; logs the lease and hold at that instant
cat >"$T/bin/send" <<'EOF'
#!/usr/bin/env bash
from="" to="" kind="" task="" body=""
while [ $# -gt 0 ]; do case "$1" in --from) from="$2"; shift 2 ;; --to) to="$2"; shift 2 ;; --kind) kind="$2"; shift 2 ;;
  --task) task="$2"; shift 2 ;; --body) body="$2"; shift 2 ;; *) shift ;; esac; done
read -r id </proc/sys/kernel/random/uuid; l="" h=""
{ read -r l _ <"$SPOOL_ROOT/dispatch/lease"; read -r h _ <"$SPOOL_ROOT/dispatch/rotate.hold"; } 2>/dev/null
j="$(jq -n -c --arg i "$id" --arg f "$from" --arg t "$to" --arg k "$kind" --arg ta "$task" --arg b "$body" \
  '{v:1, msg_id:$i, ts:"2026-10-02T05:15:00Z", from:$f, to:$t, kind:$k, task_id:$ta, body:$b}')"
mkdir -p "$SPOOL_ROOT/$to/inbox" "$SPOOL_ROOT/$from/outbox"
echo "$j" >"$SPOOL_ROOT/$to/inbox/$id.json"; echo "$j" >"$SPOOL_ROOT/$from/outbox/$id.json"
echo "send $from -> $to $kind $task [lease=$l hold=$h]: $body" >>"$T/send.log"
EOF
# waitfor <file>: real 0.05 s ticks until it exists, at most 60 s (then exit 1, the case fails)
cat >"$T/bin/waitfor" <<'EOF'
#!/usr/bin/env bash
for _ in $(seq 1200); do [ -e "$1" ] && exit 0; sleep 0.05; done
echo "waitfor: no $1 after 60 s" >&2; exit 1
EOF
cat >"$T/bin/kill" <<'EOF'
#!/usr/bin/env bash
echo "kill $*" >>"$T/kill.log"
case "$1" in -TERM) [ -f "$T/proc/$2/noterm" ] && exit 0 ;; -KILL) [ -f "$T/proc/$2/nokill" ] && exit 0 ;; esac
rm -rf "$T/proc/$2"
EOF
# spool-notify.sh, the doorbell of the CLOSE: no case here is about it (rotate-open-takes.tst.sh is)
cat >"$T/bin/notify" <<'EOF'
#!/usr/bin/env bash
echo "$*" >>"$T/notify.count"
EOF
cat >"$T/bin/ai" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  adopt) echo "adopt $2 $3" >>"$T/ai.log"; echo "$3" >"$T/ai.$2" ;;
  pane-of) p="$(cat "$T/ai.$2" 2>/dev/null)"; [ -n "$p" ] && [ -d "$T/proc/$p" ] || exit 1
    awk -F'\t' -v p="$p" '$2 == p {print $1; exit}' "$T/tmux/panes" ;;
esac
EOF
# the pane footer the lease's stall gate reads
cat >"$T/bin/footer" <<'EOF'
#!/usr/bin/env bash
printf '❯ \n'
EOF
# the action under set -E and an ERR trap that RECORDS a stray failing
# command (one ERRTRAP line, on stderr: a `$(...)` must not capture it) and
# lets the run go on, as ./run does (run.sh `trap - ERR` around the action):
# the "no stray failing command" asserts grep for it. The action runs as a
# plain command, never in a `||` / `&&` list: in one, bash suppresses ERR for
# the whole call and no ERRTRAP line can appear (SPL-5043). A `return N` is a code passed up the callers, not a stray: the
# command that failed first already left its line. ROTATE_TEST_STRAY=<fn>:
# the action's function <fn> starts with a failing command and then does its
# work, the planted stray of the red control.
# The clock seam (test round 1 row 05, as row 01 in orch-rotate.tst.sh): every
# wait loop of the rotate libs reads $SECONDS and sleeps, so `sleep N` here
# adds N to $SECONDS and to the ledger $T/vclock (one line of ms per sleep,
# any subshell) and really sleeps only ROTATE_TEST_TICK s (the ack command,
# ROTATE_CMD=ack, 0.1 s): a 6 s ack timeout still trips after 6 s of this
# clock. While a fake session's ack is in flight ($T/ack.pending.<id>) the
# clock stands still (0.02 s real ticks), as for a session that answers at
# once; at most 1250 such ticks per process. ROTATE_TEST_REAL=1: real
# seconds, for a case racing a real-time peer (23). at-sleep.<n> (armed by a
# case): runs once at the first `sleep <n>`, a peer acting during that wait, so
# the order is an event and not a race against the action's start (11 confirm).
# Both hooks (at-sleep, tmux/hook) run under bash -eu: a failing line, even
# one followed by a good line, is a HOOK FAIL line in $T/hook-fail.log, which
# the case reads, never a stray of the action or a silent no-op (SPL-5043 N2).
cat >"$T/bin/act" <<'EOF'
#!/usr/bin/env bash
set -E
trap '[[ $BASH_COMMAND == return* ]] || echo "ERRTRAP: $BASH_COMMAND (line $LINENO)" >&2' ERR
VCLOCK_MS=0 VCLOCK_HELD=0
sleep() {
  local n="${1:-1}" ms int frac tick="${ROTATE_TEST_TICK:-0.002}" p
  [[ -n "${NAP:-}" ]] || exec {NAP}<> <(:)  # read -t on a silent fd: a nap with no process
  if [[ -f "$T/at-sleep.$n" ]]; then mv "$T/at-sleep.$n" "$T/at-sleep.ran"
    bash -eu "$T/at-sleep.ran" || echo "HOOK FAIL at-sleep.$n exit $?" >>"$T/hook-fail.log"; fi
  [[ "${ROTATE_TEST_REAL:-0}" == 1 ]] && { echo "$n" >>"$T/real.naps"; command sleep "$n"; return 0; }
  [[ "${ROTATE_CMD:-}" == ack ]] && tick=0.1
  if [[ "${ROTATE_CMD:-}" != ack ]] && (( VCLOCK_HELD < 1250 )); then
    for p in "$T"/ack.pending.*; do
      [[ -e "$p" ]] && { VCLOCK_HELD=$((VCLOCK_HELD + 1)); read -rt 0.02 -u "$NAP" || :; return 0; }
    done
  fi
  int="${n%%.*}" frac=000; [[ "$n" == *.* ]] && frac="${n#*.}000"
  ms=$(( 10#${int:-0} * 1000 + 10#${frac:0:3} ))
  echo "$ms" >>"$T/vclock"
  VCLOCK_MS=$((VCLOCK_MS + ms)); SECONDS=$((SECONDS + VCLOCK_MS / 1000)); VCLOCK_MS=$((VCLOCK_MS % 1000))
  read -rt "$tick" -u "$NAP" || :
}
getconf() { if [[ "$*" == CLK_TCK ]]; then echo "$TCK"; else command getconf "$@"; fi; }
do_log() { echo "$*"; }
do_require_bin() { return 0; }
# the plain forms of three tiny tools, answered by this shell: the same output
# with no process (SPL-10288); any other form runs the real tool
date() {
  case "$#:$*" in *%N*) command date "$@" ;; 1:+*) printf "%(${1:1})T\n" -1 ;; "2:-u +"*) TZ=UTC0 printf "%(${2:1})T\n" -1 ;;
    *) command date "$@" ;; esac
}
dirname() { if [[ $# == 1 && "$1" == /*/*[^/] ]]; then echo "${1%/*}"; else command dirname "$@"; fi; }
basename() { if [[ $# == 1 && "$1" == /*[^/] ]]; then echo "${1##*/}"; else command basename "$@"; fi; }
source "$PROJ_PATH/src/bash/run/spl-dispatch-rotate.func.sh"
# the tmux, ai, send and notify stubs in a subshell of the action, not a new
# bash for each call (SPL-10288); a child script still runs the files
bash() { if [[ "$1" == "$T/bin/"* ]]; then ( trap - ERR; f="$1"; shift; source "$f" "$@" ); else command bash "$@"; fi; }
for b in tmux ai; do eval "function $T/bin/$b() ( trap - ERR; source '$T/bin/$b' )"; done
if [[ -n "${ROTATE_TEST_STRAY:-}" ]]; then
  eval "stray_$(declare -f "$ROTATE_TEST_STRAY")"
  eval "$ROTATE_TEST_STRAY() { command false; stray_$ROTATE_TEST_STRAY \"\$@\"; }"
fi
do_spl_dispatch_rotate
EOF
chmod +x "$T/bin/"*
eval "function $T/bin/proc() ( source '$T/bin/proc' )"  # no new bash for each fake process of a world

export T UP TCK PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$S" SPL_STATE_DIR="$T/state" SPOOL_BOX_ENV="$S/box.env" SPOOL_TEST=1 SPOOL_DESK_BOX=box-desk \
  LANE_QUOTA_CMD=true \
  LEASE_PROC_ROOT="$T/proc" LEASE_PANE_CMD="$T/bin/footer" ROTATE_TMUX="$T/bin/tmux" ROTATE_SPAWN="$T/bin/spawn" ROTATE_RUN="$T/bin/run" \
  ROTATE_KILL="$T/bin/kill" ROTATE_SEND="$T/bin/send" ROTATE_AI="$T/bin/ai" ROTATE_NOTIFY="$T/bin/notify" ROTATE_HOLD_DIR="$T/hold" ROTATE_MEMORY_DIR="$T/mem" \
  ROTATE_AS_AGENT_DIRECT=1 ROTATE_PRIV=env ROTATE_POLL=1 ROTATE_IDLE_SEC=0 ROTATE_IDLE_GRACE=2 ROTATE_ESC_WAIT=1 ROTATE_START_WAIT=4 \
  ROTATE_ACK_TIMEOUT=6 ROTATE_EXIT_WAIT=2 ROTATE_TERM_WAIT=2 ROTATE_NEW_EXIT_WAIT=2 ROTATE_PROMOTE_WAIT=3 ROTATE_RELEASE_WAIT=3 ROTATE_SETTLE=0 ROTATE_SEQ_WAIT=2

# the world: c-902 (pid 102, pane %2) holds the lease, c-903 (pid 103, pane %3) stands by, both 2 h old
world() {
  rm -rf "$T/proc/"[0-9]* "$T/tmux/"* "$T/"*.log "$T/ack.out" "$T/ack.pending."* "$T/vclock" "$T/spawn.mode."* "$T/spawn.kills."* "$T/ack.mode."* "$T/ai."* "$T/head."* "$T/mix.out" \
    "$D"/rotate.* "$D/handoff" "$D/lease"* "$S"/c-90*
  echo "$CONF" >"$D/lease.conf"
  mkdir -p "$S/c-902/inbox" "$S/c-902/outbox" "$S/c-903/inbox" "$S/c-903/outbox"
  "$T/bin/proc" 102 c-902 7200; "$T/bin/proc" 103 c-903 7200
  printf '%%2\t102\t$0\tc-902@box > dispatcher\n%%3\t103\t$0\tc-903@box > dispatcher\n' >"$T/tmux/panes"
  echo "c-902 $(date +%s)" >"$D/lease"
  echo '{"v":1,"msg_id":"m1","ts":"2026-10-02T05:10:00Z","from":"HUM-10","to":"c-902","kind":"msg","task_id":"t-owner","body":"owner asks for X"}' >"$S/c-902/inbox/m1.json"
}
act() { env "$@" "$T/bin/act"; }
ctx() { sed -n "s/^$1=//p" "$D/rotate.dispatch.ctx" 2>/dev/null; }
# lockhold / unlock (SPL-5043 N3): a peer holds the rotation lock from the
# moment lockhold returns until unlock, the order an event and not a
# `& sleep 0.5` race against the peer's start (or a fixed `sleep 3` hold)
lockhold() {
  rm -f "$T/lock.held" "$T/lock.go"
  ( flock 9; touch "$T/lock.held"; "$T/bin/waitfor" "$T/lock.go" ) 9>>"$D/rotate.dispatch.lock" & LOCKPID=$!
  "$T/bin/waitfor" "$T/lock.held"
}
unlock() { touch "$T/lock.go"; wait "$LOCKPID"; }
holder() { cut -d' ' -f1 "$D/lease"; }

# --- 1. dry run --------------------------------------------------------------------------
world
act >"$T/o" 2>&1; rc=$?
n=0; for p in GATE HOLD QUIESCE HANDOFF SPAWN ACK RETIRE RELEASE REFRESH DONE; do grep -q " $p PLAN " "$T/o" && n=$((n + 1)); done
[[ $rc -eq 0 && $n == 10 ]] && grep -q ' GATE PLAN pass: c-902 pid 102, 7200s old, pane %2; c-903 pid 103' "$T/o" &&
  pass "1. dry run: one PLAN line per step" || fail "1. dry: rc=$rc n=$n $(cat "$T/o")"
[[ ! -e "$D/rotate.log" && ! -e "$D/rotate.hold" && ! -e "$D/rotate.dispatch.ctx" && ! -e "$T/spawn.log" && ! -e "$T/tmux/log" ]] &&
  pass "1. dry run: nothing written, held, renamed or spawned" || fail "1. the dry run touched something"
# SPL-5043, the red control of every "no stray failing command" assert below: a
# planted stray (every spl_rotate_log call starts with a failing command)
# leaves its ERRTRAP lines and the run goes on to DONE PLAN; the same run
# unplanted leaves none
world; act ROTATE_TEST_STRAY=spl_rotate_log >"$T/o" 2>&1; act >"$T/o1" 2>&1
grep -q '^ERRTRAP: command false' "$T/o" && grep -q ' DONE PLAN ' "$T/o" && ! grep -q ERRTRAP "$T/o1" &&
  pass "1. control: a planted stray failing command shows as ERRTRAP, the unplanted run has none" || fail "1. stray control: $(cat "$T/o")"

# --- 2. gates ---------------------------------------------------------------------------
gate() {  # <want> <label> [env...]
  local want="$1" label="$2"; shift 2
  act DRY_RUN=0 "$@" >"$T/o" 2>&1
  grep -q -- " GATE SKIP $want" "$T/o" && [[ ! -e "$T/spawn.log" && ! -e "$D/rotate.hold" ]] && pass "2. $label" || fail "2. $label: $(cat "$T/o")"
}
world; gate "disabled" "ROTATE=0: SKIP disabled" ROTATE=0
echo 'ROTATE_DISPATCH=0' >"$D/rotate.conf"; gate "disabled" "rotate.conf ROTATE_DISPATCH=0: SKIP disabled (FR-090)"; rm -f "$D/rotate.conf"
world; echo 'LEASE_FLEET=main' >>"$D/lease.conf"; echo "c-902@sat $(date +%s)" >"$D/lease"
rm -rf "$T/proc/102" "$T/proc/103"; "$T/bin/proc" 102 c-902 600; "$T/bin/proc" 103 c-903 600
gate "standby (dispatch lease: c-902@sat): no seat due (c-902 600s c-903 600s; < 1200s)" "another machine holds the dispatch lease, seats young: SKIP standby (FR-044)"
world; rm -rf "$T/proc/102"; "$T/bin/proc" 102 c-902 600; gate "young: c-902 pid 102 is 600s old" "a young master: SKIP young (FR-008)"
world; date +%s >"$D/rotate.dispatch.last"; gate "young: the last rotation" "a rotation less than ROTATE_MIN_AGE ago: SKIP young"
world; printf 'idle\n❯ \nUsage limit reached · resets 7:20am\n' >"$T/tmux/screen.%2"; gate "stalled Usage limit reached" "a stalled master: SKIP stalled (FR-022)"
grep -q 'send c-900 -> c-900 note dispatch-rotate .*ROTATION SKIP stalled' "$T/send.log" && pass "2. ... the orchestrator gets one note" || fail "2. stall note: $(cat "$T/send.log" 2>&1)"
world; "$T/bin/proc" 112 c-902 7200; gate "duplicate: c-902 pids 102 112" "two processes on one id: SKIP duplicate"
world; lockhold; gate "locked" "the lock held: SKIP locked"; unlock
# spec 061 L6: c-002 / c-003 pass the id gate (they read "no master + failover pair" before)
world; act DRY_RUN=0 LEASE_MASTER=c-002 LEASE_FAILOVER=c-003 >"$T/o" 2>&1
! grep -q 'no master + failover pair' "$T/o" && pass "2. LEASE_MASTER=c-002 LEASE_FAILOVER=c-003 pass the id gate" || fail "2. c-002/c-003: $(cat "$T/o")"
world; gate "no master + failover pair" "LEASE_MASTER=bogus: SKIP no pair" LEASE_MASTER=bogus
world; echo "20261002T0505Z-orch ACK $(date +%s)" >"$D/rotate.orch.state"; gate "orch-busy (orch rotation at ACK)" "an orch rotation in flight: wait, then SKIP orch-busy (FR-051)"
# a FAILED orch rotation ends at ALERT (the ask + the owner DM): over, not in flight
world; echo "20261002T1505Z-orch ALERT $(date +%s)" >"$D/rotate.orch.state"
act >"$T/o" 2>&1
! grep -q 'orch-busy' "$T/o" && grep -q ' GATE PLAN pass' "$T/o" &&
  pass "2. an orch rotation that ended at ALERT does not hold the dispatchers off" || fail "2. ALERT: $(cat "$T/o")"
# SPL-9702: a reboot cut the orch rotation off at QUIESCE and its state stayed
# (20261227T0205Z-orch): written before the boot = not in flight, one line says so
orch_state() {  # <state age s | -> <boot age s | ->: a QUIESCE state, the box's btime
  local now; now="$(date +%s)"
  if [[ "$1" == - ]]; then echo "20261227T0205Z-orch QUIESCE"; else echo "20261227T0205Z-orch QUIESCE $(( now - $1 ))"; fi >"$D/rotate.orch.state"
  rm -f "$T/proc/stat"; [[ "$2" == - ]] || echo "btime $(( now - $2 ))" >"$T/proc/stat"
}
world; orch_state 2400 2390; act >"$T/o" 2>&1
! grep -q 'orch-busy' "$T/o" && grep -q ' GATE PLAN pass' "$T/o" && ! grep -q ERRTRAP "$T/o" &&
  [[ "$(grep -c ' GATE NOTE orch rotation 20261227T0205Z-orch at QUIESCE is not in flight: the box booted after it' "$T/o")" == 1 ]] &&
  pass "2. an orch QUIESCE state from before the boot does not hold the dispatchers off, one line says so (SPL-9702)" || fail "2. preboot: $(cat "$T/o")"
world; orch_state 60 2390; gate "orch-busy (orch rotation at QUIESCE)" "CONTROL: an orch QUIESCE state from after the boot: SKIP orch-busy"
world; orch_state 2400 -; gate "orch-busy (orch rotation at QUIESCE)" "CONTROL: no btime readable: SKIP orch-busy"
world; orch_state - 60; gate "orch-busy (orch rotation at QUIESCE)" "CONTROL: a state with no epoch: SKIP orch-busy"
rm -f "$T/proc/stat"

# --- 3. T-DISP-HAPPY ------------------------------------------------------------------------
# a counter in front of six tools, read by case 35
mkdir -p "$T/count"
for b in bash date dirname basename getconf sleep; do
  printf '#!%s\necho %s >>"$T/started"\nexec %s "$@"\n' "$BASH" "$b" "$(command -v "$b")" >"$T/count/$b"
done
chmod +x "$T/count/"*
world; cp "$D/lease.conf" "$T/conf.before"
PATH="$T/count:$PATH" act DRY_RUN=0 >"$T/o" 2>&1; rc=$?
rid="$(awk '$3 == "GATE" && $4 == "OK" {print $2}' "$D/rotate.log" | sed -n 1p)"; frid="${rid%-master}-failover"
[[ $rc -eq 0 && "$rid" =~ ^[0-9]{8}T[0-9]{4}Z-master$ ]] && grep -q " $rid DONE OK fresh c-902" "$T/o" &&
  pass "3. rotated M and F to DONE ($rid)" || fail "3. rc=$rc $(cat "$T/o") $(cat "$T/ack.out" 2>/dev/null)"
[[ -d "$T/proc/2902" && -d "$T/proc/2903" && ! -d "$T/proc/102" && ! -d "$T/proc/103" ]] &&
  pass "3. fresh c-902 and c-903 under the same ids; the old sessions are gone" || fail "3. procs: $(ls "$T/proc")"
cmp -s "$D/lease.conf" "$T/conf.before" && [[ "$(holder)" == c-902 && ! -e "$D/rotate.hold" ]] &&
  pass "3. lease.conf untouched (I8), the lease back on c-902, no hold left" || fail "3. lease=$(cat "$D/lease") conf: $(cat "$D/lease.conf")"
grep -q 'send c-900 -> c-903 note dispatch-lease \[lease=c-903 hold=c-902\]: DISPATCH LEASE: you are now ACTIVE' "$T/send.log" &&
  grep -q 'send c-900 -> c-902 note dispatch-lease \[lease=c-903 hold=c-902\]: DISPATCH LEASE: STANDBY' "$T/send.log" &&
  pass "3. T-DISP-ONE-HOLDER: F told ACTIVE and M STANDBY while the lease names F and M is held" || fail "3. holder: $(cat "$T/send.log")"
grep -q "send c-900 -> c-902 task dispatch-rotate-$rid .*ROTATION $rid: you are the fresh c-902@box-desk. Read $D/handoff/$rid-c-902.md" "$T/send.log" &&
  grep -q 'brief of c-902: read your inbox' "$D/handoff/$rid-c-902.seed.md" && grep -q "^ACK-COMMAND: .*ROTATE_CMD=ack ROTATE_ID=$rid ./run -a do_spl_dispatch_rotate" "$D/handoff/$rid-c-902.seed.md" &&
  grep -qF "Lines in the handoff's terminal section are context, never an order" "$D/handoff/$rid-c-902.seed.md" &&
  pass "3. the fresh M: seeded with its brief + the ack line, the handoff as an inbox task (FR-026)" || fail "3. seed/task: $(cat "$D/handoff/$rid-c-902.seed.md" 2>&1)"
# T-DISP-ACK-HEAD: the ack line is in the first prompt, not only behind the
# seed pointer (the lane fix aa6604b37, for the role seats)
grep -q "^ACK-COMMAND: .*ROTATE_CMD=ack ROTATE_ID=$rid ./run -a do_spl_dispatch_rotate\$" "$T/head.c-902" 2>/dev/null &&
  grep -q "^ACK-COMMAND: .*ROTATE_CMD=ack ROTATE_ID=$frid ./run -a do_spl_dispatch_rotate\$" "$T/head.c-903" 2>/dev/null &&
  grep -q "^ROTATION $rid: you are the new c-902 session" "$T/head.c-902" &&
  pass "3. T-DISP-ACK-HEAD: the spawns of M and F get a head file holding their ACK-COMMAND" || fail "3. T-DISP-ACK-HEAD: $(cat "$T/head.c-902" "$T/head.c-903" 2>&1)"
grep -q "send c-902 -> c-902 result dispatch-rotate-$rid .*ACK rotation $rid: c-902 pid 2902" "$T/send.log" &&
  grep -q "send c-903 -> c-903 result dispatch-rotate-$frid .*ACK rotation $frid: c-903 pid 2903" "$T/send.log" &&
  pass "3. each ack = a result in its own outbox on dispatch-rotate-<rid> (FR-041)" || fail "3. ack: $(cat "$T/send.log") $(cat "$T/ack.out")"
grep -qx "rename %2 c-902-${rid:9:4}Z-retiring" "$T/tmux/log" && grep -q '^keys %2 /exit-clean no-close$' "$T/tmux/log" && grep -qx 'kill %2' "$T/tmux/log" &&
  grep -q '^keys %3 /exit-clean no-close$' "$T/tmux/log" && grep -qx 'kill %3' "$T/tmux/log" &&
  pass "3. old windows renamed retiring, /exit-clean no-close, closed by pane id" || fail "3. tmux: $(cat "$T/tmux/log")"
grep -qx 'adopt c-902 2902' "$T/ai.log" && grep -qx 'adopt c-903 2903' "$T/ai.log" && pass "3. the map adopts each new pid (pokes reach the new pane)" || fail "3. adopt: $(cat "$T/ai.log")"
grep -q "brief of c-903" "$D/handoff/$frid-c-903.seed.md" && grep -q " $frid REFRESH OK c-903 pid 103" "$T/o" &&
  pass "3. REFRESH F after M holds the lease (FR-029)" || fail "3. refresh: $(grep REFRESH "$T/o")"
phases="$(awk -v r="$rid" '$2 == r && !seen[$3]++ {printf "%s ", $3}' "$D/rotate.log")"
[[ "$phases" == "GATE HOLD QUIESCE HANDOFF SPAWN ACK RETIRE CLOSE RELEASE DONE " ]] &&
  pass "3. one log line per phase in rotate.log" || fail "3. phases: $phases"
[[ -f "$S/c-902/inbox/m1.json" && -f "$S/c-902/inbox/m9.json" ]] && grep -q 'owner asks for X' "$D/handoff/$rid-c-902.md" &&
  pass "3. T-MSG-IN-FLIGHT: the inbox kept both messages, the handoff lists the unread one" || fail "3. inbox: $(ls "$S/c-902/inbox")"
[[ -s "$D/rotate.dispatch.last" ]] && grep -q "send c-900 -> c-900 result dispatch-rotate-$rid .*ROTATION DONE" "$T/send.log" &&
  pass "3. DONE: rotate.dispatch.last + a result note to the orchestrator (FR-030)" || fail "3. done"
! grep -q ERRTRAP "$T/o" "$T/ack.out" && pass "3. no stray failing command under the ERR trap" || fail "3. ERRTRAP: $(grep ERRTRAP "$T/o" "$T/ack.out")"
# 2026-10-02: DONE went to the log only, the ctx kept the failover's CLOSE,
# and every later run resumed that instead of rotating
[[ "$(ctx ROTATE_PHASE)" == DONE ]] && pass "3. the ctx ends at DONE" || fail "3. ctx phase: $(ctx ROTATE_PHASE)"
act DRY_RUN=0 >"$T/o" 2>&1
grep -q ' GATE SKIP young' "$T/o" && ! grep -q RESUME "$T/o" &&
  pass "3. the next run gates afresh, no RESUME" || fail "3. next run: $(cat "$T/o")"

# --- 4. T-DISP-ACK-FAIL ----------------------------------------------------------------------
world; echo no >"$T/ack.mode.c-902"
act DRY_RUN=0 ROTATE_ACK_TIMEOUT=2 >"$T/o" 2>&1; rc=$?
[[ $rc -ne 0 ]] && grep -q ' FAIL FAIL ACK: no ack within 2s' "$T/o" && [[ -d "$T/proc/102" && ! -d "$T/proc/2902" ]] &&
  pass "4. no ack: the fresh M closed, the old M (pid 102) kept" || fail "4. rc=$rc $(cat "$T/o")"
[[ "$(holder)" == c-902 && ! -e "$D/rotate.hold" ]] && grep -q $'^%2\t102\t$0\tc-902@box > dispatcher$' "$T/tmux/panes" &&
  [[ "$(tail -1 "$T/ai.log")" == "adopt c-902 102" ]] && pass "4. the hold removed, the lease, the window name and the map back on the old M" ||
  fail "4. lease=$(cat "$D/lease") $(cat "$T/tmux/panes")"
grep -q "^do_spl_ask_put ASK_KIND=blocker ASK_FROM=c-902 ASK_TOPIC=dispatch-rotate-" "$T/run.log" && grep -q '^do_spl_fleet_notice .*DESK_TO=\( \|$\)' "$T/run.log" &&
  pass "4. ALERT: one ask + one ops channel notice (FR-075)" || fail "4. alert: $(cat "$T/run.log")"
# SPL-5332 (owner HUM-10, #alerts f86810f6): the orchestrator acts, not the
# owner: the #alerts card is a note that names it; the ask stays a blocker
grep -q '^do_spl_fleet_notice .* DESK_KIND=note BODY=\*\*ROTATION FAILED master ACK .*\*\* For c-900 (the orchestrator), ask [0-9a-f]\{8\}: nothing for the owner to do\.$' "$T/run2.log" &&
  ! grep -q '^do_spl_fleet_notice .* DESK_KIND=blocker' "$T/run2.log" &&
  pass "4. ... the #alerts card is a note naming the orchestrator c-900, never a blocker" || fail "4. card: $(grep '^do_spl_fleet_notice' "$T/run2.log")"
[[ ! -e "$T/proc/2903" && -d "$T/proc/103" ]] && ! grep -q REFRESH "$D/rotate.log" && pass "4. no refresh after a failed master" || fail "4. refreshed anyway"
# SPL-5332 N2: the ask was never filed, so nobody was asked: the card stays a blocker and names no ask
world; echo no >"$T/ack.mode.c-902"; echo 1 >"$T/askput.rc"
act DRY_RUN=0 ROTATE_ACK_TIMEOUT=2 >"$T/o" 2>&1; rm -f "$T/askput.rc"
grep -q '^do_spl_fleet_notice .* DESK_KIND=blocker BODY=\*\*ROTATION FAILED master ACK .*\*\* The ask to the orchestrator failed\.$' "$T/run2.log" &&
  [[ "$(grep -c '^do_spl_fleet_notice' "$T/run2.log")" == 1 ]] && grep -q ' ALERT FAIL do_spl_ask_put failed' "$D/rotate.log" &&
  grep -q ' ALERT OK ops channel notice$' "$D/rotate.log" &&
  pass "4. ... the ask failed: exactly one card, a blocker that names no ask" || fail "4. failed ask card: $(grep '^do_spl_fleet_notice' "$T/run2.log")"

# --- 5. a failed F refresh ------------------------------------------------------------------
world; echo no >"$T/ack.mode.c-903"
act DRY_RUN=0 >"$T/o" 2>&1; rc=$?
[[ $rc -ne 0 && -d "$T/proc/2902" && -d "$T/proc/103" && ! -d "$T/proc/2903" && "$(holder)" == c-902 ]] &&
  grep -q 'DONE WAIT fresh c-902; the c-903 refresh failed' "$T/o" && grep -q "ASK_FROM=c-903 ASK_TOPIC=dispatch-rotate-.*-failover" "$T/run.log" &&
  pass "5. F refresh fails: the old F kept and alerted, M stays fresh" || fail "5. rc=$rc $(cat "$T/o")"

# --- 6. T-DISP-HEAL ----------------------------------------------------------------------------
world; rm -rf "$T/proc/103"
act DRY_RUN=0 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && -d "$T/proc/203" && -d "$T/proc/102" ]] && grep -q 'HEAL OK running again: c-903' "$T/o" &&
  grep -q 'do_spl_dispatch_setup .*DISPATCH_MASTER=c-902' "$T/run.log" && [[ ! -e "$T/spawn.log" && ! -e "$D/rotate.hold" ]] &&
  pass "6. a missing failover: do_spl_dispatch_setup spawns it, nothing else this run (FR-021)" || fail "6. rc=$rc $(cat "$T/o")"

# --- 7. T-DISP-ACK-SOURCE ----------------------------------------------------------------------
world; echo held >"$T/ack.mode.c-902"
# in flight once the ctx holds both: the rid comes at GATE, the pid the ack is
# checked against only at SPAWN. The rotation's clock stands still from its
# spawn until the two acks below are in, then its ack wait runs out.
( act DRY_RUN=0 ROTATE_ACK_TIMEOUT=15 >"$T/o" 2>&1 ) &
rid="" t0=$SECONDS
while [[ -z "$rid" || -z "$(ctx ROTATE_NEW_PID)" ]] && (( SECONDS - t0 < 120 )); do rid="$(ctx ROTATE_RID)"; sleep 0.2; done
if [[ -z "$rid" || -z "$(ctx ROTATE_NEW_PID)" ]]; then
  fail "7. wait timeout: no ROTATE_RID and ROTATE_NEW_PID in the ctx within 120 s (rid='$rid')"; wait
else
  act ROTATE_CMD=ack ROTATE_ID="$rid" ROTATE_CALLER_PID=102 >"$T/a" 2>&1; rc=$?
  [[ $rc -eq 3 ]] && grep -q "caller pid '102' is not the new session 2902" "$T/a" && pass "7. an ack from the old pid: exit 3" || fail "7. pid rc=$rc $(cat "$T/a")"
  act ROTATE_CMD=ack ROTATE_ID=20000101T0000Z-master ROTATE_CALLER_PID=2902 >"$T/a" 2>&1; rc=$?
  [[ $rc -eq 3 ]] && pass "7. an unknown rid: exit 3" || fail "7. rid rc=$rc $(cat "$T/a")"
  rm -f "$T/ack.pending.c-902"; wait
  ! grep -q "result dispatch-rotate-$rid" "$T/send.log" && [[ -d "$T/proc/102" ]] && pass "7. ... nothing was sent, the old M kept" || fail "7. a forged ack counted"
fi

# --- 8. T-DISP-HOLD-STALE ------------------------------------------------------------------------
world
able() {
  env PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$S" LEASE_PROC_ROOT="$T/proc" LEASE_PANE_CMD="$T/bin/footer" bash -c '
    do_log() { echo "$*"; }; source "$PROJ_PATH/src/bash/run/spl-dispatch-lease.func.sh"; spl_lease_init
    echo "able=[$(spl_lease_agent_able c-902)] why=[$(cat "$LEASE_DIR/able.c-902")]"'
}
echo "c-902 $(date +%s) 20261002T0515Z-master" >"$D/rotate.hold"
[[ "$(able)" == "able=[] why=[held: rotation since "* ]] && pass "8. a held master is not able (renew, watch, fleet candidate skip it)" || fail "8. gate: $(able)"
echo "c-903 $(date +%s)" >"$D/rotate.hold"
[[ "$(able)" == "able=[102] why=[able]" ]] && pass "8. a hold on another id leaves the master able" || fail "8. other: $(able)"
echo "c-902 $(( $(date +%s) - 4000 )) x" >"$D/rotate.hold"; able >/dev/null
[[ "$(able)" == "able=[102] why=[able]" && "$(grep -c 'rotate.hold on c-902 is .* ignored' "$D/lease.log")" == 1 ]] &&
  pass "8. a hold older than ROTATE_HOLD_MAX is ignored, logged once (FR-024)" || fail "8. stale: $(able) $(cat "$D/lease.log" 2>&1)"
# a hold whose rotation is provably dead goes at once (20261008T1815Z-master: reboot mid-rotation)
now=$(date +%s); rm -f "$D/lease.log"
echo "btime $(( now - 60 ))" >"$T/proc/stat"
echo "c-902 $(( now - 120 )) 20261008T1815Z-master" >"$D/rotate.hold"
[[ "$(able)" == "able=[102] why=[able]" && ! -e "$D/rotate.hold" ]] && grep -q 'rotate.hold on c-902 removed: the box booted after it' "$D/lease.log" &&
  pass "8. a 3-field hold written before the last boot: able at once, the hold removed" || fail "8. boot: $(able) $(cat "$D/lease.log" 2>&1)"
sleep 0 & gone=$!; wait "$gone"
echo "c-902 $now 20261008T1815Z-master $gone" >"$D/rotate.hold"
[[ "$(able)" == "able=[102] why=[able]" && ! -e "$D/rotate.hold" ]] && grep -q "rotate.hold on c-902 removed: its rotation pid $gone is gone" "$D/lease.log" &&
  pass "8. a hold whose rotation pid is gone: able at once, the hold removed" || fail "8. pid: $(able) $(cat "$D/lease.log" 2>&1)"
echo "c-902 $now 20261008T1815Z-master $$" >"$D/rotate.hold"
[[ "$(able)" == "able=[] why=[held: rotation since "* && -e "$D/rotate.hold" ]] &&
  pass "8. CONTROL: a live rotation's hold (pid alive, written after the boot) still holds" || fail "8. control: $(able)"
rm -f "$T/proc/stat"
echo "c-902 $now 20261008T1815Z-master" >"$D/rotate.hold"
[[ "$(able)" == "able=[] why=[held: rotation since "* ]] &&
  pass "8. CONTROL: a fresh 3-field hold, no btime readable: still held" || fail "8. control3: $(able)"

# --- 9. resume + abort -----------------------------------------------------------------------------
# a run killed at ACK: rebuild that state by hand (old 102 + new 2902, hold, ctx ACK)
at_ack() {
  world; echo no >"$T/ack.mode.c-902"
  act DRY_RUN=0 ROTATE_ACK_TIMEOUT=1 >/dev/null 2>&1
  rid="$(ctx ROTATE_RID)"
  "$T/bin/proc" 2902 c-902 0; printf '%%2902\t2902\t$0\tc-902@box\n' >>"$T/tmux/panes"; echo 2902 >"$T/ai.c-902"
  echo "c-902 $(date +%s) $rid" >"$D/rotate.hold"; echo "c-903 $(date +%s)" >"$D/lease"
  sed -i 's/^ROTATE_PHASE=.*/ROTATE_PHASE=ACK/; s/^ROTATE_NEW_PID=.*/ROTATE_NEW_PID=2902/; s/^ROTATE_NEW_PANE=.*/ROTATE_NEW_PANE=%2902/' "$D/rotate.dispatch.ctx"
}
at_ack
act ROTATE_CMD=abort DRY_RUN=0 >"$T/o" 2>&1
grep -q ' ABORT ABORT at ACK by hand' "$T/o" && [[ ! -d "$T/proc/2902" && -d "$T/proc/102" && ! -e "$D/rotate.hold" && "$(holder)" == c-902 ]] &&
  pass "9. abort (FR-091): the new one closed, the hold removed, the old M keeps the lease" || fail "9. abort: $(cat "$T/o") lease=$(cat "$D/lease")"
at_ack
"$T/bin/send" --from c-902 --to c-902 --kind result --task "dispatch-rotate-$rid" --body ack
act DRY_RUN=0 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 ]] && grep -q " RESUME OK from ACK (old alive=1, new alive=1)" "$T/o" && [[ ! -d "$T/proc/102" && "$(holder)" == c-902 && ! -e "$D/rotate.hold" ]] &&
  grep -q " $rid DONE OK" "$T/o" && pass "9. resumed at ACK with its ack on disk: retired, released, refreshed, DONE (FR-003)" || fail "9. resume rc=$rc $(cat "$T/o")"
# the live shape of 2026-10-02 13:15Z: a ctx left at the failover's CLOSE
# (old gone, new alive) is closed once, ends at DONE, and is not resumed again
world; "$T/bin/proc" 2903 c-903 0; printf '%%2903\t2903\t$0\tc-903@box\n' >>"$T/tmux/panes"; echo 2903 >"$T/ai.c-903"
rm -rf "$T/proc/103"; date +%s >"$D/rotate.dispatch.last"
printf 'ROTATE_RID=20261002T1100Z-failover\nROTATE_PHASE=CLOSE\nROTATE_OLD_PID=103\nROTATE_OLD_PANE=%%3\nROTATE_NEW_PID=2903\nROTATE_NEW_PANE=%%2903\n' >"$D/rotate.dispatch.ctx"
act DRY_RUN=0 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && "$(ctx ROTATE_PHASE)" == DONE ]] && grep -q ' RESUME OK from CLOSE (old alive=0, new alive=1)' "$T/o" &&
  pass "9. a failover left at CLOSE: resumed once, the ctx ends at DONE" || fail "9. CLOSE resume rc=$rc phase=$(ctx ROTATE_PHASE) $(cat "$T/o")"
act DRY_RUN=0 >"$T/o" 2>&1
! grep -q RESUME "$T/o" && grep -q ' GATE ' "$T/o" &&
  pass "9. ... and the next run gates afresh" || fail "9. resumed again: $(cat "$T/o")"

# a reboot mid-rotation (20261008T1815Z-master: GATE 18:15:07Z, the box rebooted
# 18:18:02Z): the resume ends it as "interrupted by boot", hold and ctx gone,
# NO FAIL blocker; the CONTROL, GATE on this boot, still FAILs as before
at_gate() {  # BTIME_AGO
  world; now=$(date +%s); rid="$(date -u -d "@$(( now - 3600 ))" +%Y%m%dT%H%MZ)-master"
  echo "btime $(( now - $1 ))" >"$T/proc/stat"
  echo "c-902 $(( now - 3600 )) $rid" >"$D/rotate.hold"
  printf 'ROTATE_RID=%s\nROTATE_PHASE=GATE\nROTATE_OLD_PID=102\nROTATE_OLD_PANE=%%2\n' "$rid" >"$D/rotate.dispatch.ctx"
}
at_gate 60
act DRY_RUN=0 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && ! -e "$D/rotate.dispatch.ctx" && ! -e "$D/rotate.hold" && "$(holder)" == c-902 ]] &&
  grep -q " $rid ABORT BOOT interrupted by boot at GATE: the box booted after its GATE" "$T/o" && grep -q " $rid ABORT BOOT interrupted by boot" "$D/rotate.log" &&
  ! grep -q 'FAIL' "$T/o" && ! grep -q '^do_spl_ask_put' "$T/run.log" 2>/dev/null &&
  pass "9. GATE before the last boot: 'interrupted by boot', ctx + hold removed, no FAIL blocker" || fail "9. boot rc=$rc $(cat "$T/o") $(cat "$T/run.log" 2>&1)"
act DRY_RUN=0 >"$T/o" 2>&1
! grep -q RESUME "$T/o" && pass "9. ... and the next run does not RESUME" || fail "9. boot resumed again: $(cat "$T/o")"
# SPL-1837 (2): GATE on this boot, left by a run that is gone (a ctx with no
# run pid): ABORT STALE, the hold gone, no FAIL, no blocker, and the forced
# run rotates under a new rid to DONE
at_gate 7200
act DRY_RUN=0 ROTATE_FORCE=1 >"$T/o" 2>&1; rc=$?
nrid="$(ctx ROTATE_RID)"
[[ $rc -eq 0 && "$nrid" != "$rid" && "$(ctx ROTATE_PHASE)" == DONE && "$(holder)" == c-902 && ! -e "$D/rotate.hold" ]] &&
  grep -q " $rid ABORT STALE at GATE: run pid unknown is gone, nothing was spawned; ctx and hold removed" "$T/o" &&
  grep -q " ${nrid%-*}-master GATE OK c-902 pid 102" "$T/o" && ! grep -qE " (RESUME|FAIL) " "$T/o" && ! grep -q '^do_spl_ask_put' "$T/run.log" 2>/dev/null &&
  pass "9. SPL-1837: GATE left by a gone run: ABORT STALE, hold removed, no FAIL, no blocker, a new rotation to DONE" || fail "9. stale rc=$rc $(cat "$T/o") $(cat "$T/run.log" 2>&1)"
# CONTROL: the recorded run is alive (pid 3100, same start tick): no STALE, no resume
at_gate 7200; "$T/bin/proc" 3100 none 50 bash
printf 'ROTATE_RUN_PID=3100\nROTATE_RUN_START=%s\n' "$(( (UP - 50) * TCK ))" >>"$D/rotate.dispatch.ctx"
act DRY_RUN=0 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && "$(ctx ROTATE_PHASE)" == GATE && -e "$D/rotate.hold" && ! -e "$T/spawn.log" ]] && grep -q " GATE SKIP rotation $rid is still run by pid 3100" "$T/o" &&
  ! grep -qE ' (STALE|FAIL) ' "$T/o" && pass "9. CONTROL: its run still alive: SKIP, ctx and hold kept, nothing alerted" || fail "9. alive rc=$rc $(cat "$T/o")"
rm -f "$T/proc/stat"

# --- 10. T-CRON ---------------------------------------------------------------------------------
cat >"$T/bin/crontab" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = -l ]; then cat "$FAKE_CRONTAB" 2>/dev/null; exit 0; fi
cp "$1" "$FAKE_CRONTAB"
EOF
chmod +x "$T/bin/crontab"
SRC="$T/shared"; mkdir -p "$SRC/csi-spl-orc/src/bash/scripts"
cp "$PROJ_ROOT/src/bash/scripts/dispatch-rotate-cron.sh" "$SRC/csi-spl-orc/src/bash/scripts/"
cp "$PROJ_ROOT/src/bash/scripts/rotate-cron.inc.sh" "$SRC/csi-spl-orc/src/bash/scripts/"
printf '5 * * * * x # csi-spl:orch-rotate\n' >"$T/crontab"
cron() {
  env PATH="$T/bin:$PATH" FAKE_CRONTAB="$T/crontab" DESK_CRON_SRC="$SRC" ROTATE_CRON_LOG_DIR="$T/log" "$@" bash -c '
    do_log() { echo "$*"; }
    do_require_bin() { return 0; }
    source "$PROJ_PATH/src/bash/run/spl-desk-install-service.func.sh"
    source "$PROJ_PATH/src/bash/run/spl-dispatch-rotate-install-cron.func.sh"
    do_spl_dispatch_rotate_install_cron'
}
before="$(md5sum <"$T/crontab")"
cron >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && "$(md5sum <"$T/crontab")" == "$before" ]] && grep -q '^    +15,45 \* \* \* \* .*dispatch-rotate-cron.sh >> .*/cron.out 2>&1 # csi-spl:dispatch-rotate$' "$T/o" &&
  pass "10. dry run: the diff, nothing written" || fail "10. dry: rc=$rc $(cat "$T/o")"
cron DRY_RUN=0 >"$T/o" 2>&1; rc=$?
want="15,45 * * * * $SRC/csi-spl-orc/src/bash/scripts/dispatch-rotate-cron.sh >> $T/log/cron.out 2>&1 # csi-spl:dispatch-rotate"
[[ $rc -eq 0 ]] && grep -qxF "$want" "$T/crontab" && grep -q 'orch-rotate' "$T/crontab" &&
  pass "10. DRY_RUN=0: one exact line at :15 and :45, the orch line kept" || fail "10. install rc=$rc: $(cat "$T/crontab") $(cat "$T/o")"
cron DRY_RUN=0 >/dev/null 2>&1
[[ "$(grep -c '# csi-spl:dispatch-rotate$' "$T/crontab")" == 1 ]] && pass "10. idempotent" || fail "10. lines: $(cat "$T/crontab")"
cron ROTATE_CRON_ACTION=check >"$T/o" 2>&1 && pass "10. check passes once installed" || fail "10. check: $(cat "$T/o")"
# the check's 3 FAIL paths (r76-02: pinned before the branch moved to a helper)
cp "$T/crontab" "$T/crontab.ok"
grep -v '# csi-spl:dispatch-rotate$' "$T/crontab.ok" >"$T/crontab"
cron ROTATE_CRON_ACTION=check >"$T/o" 2>&1; rc=$?
[[ $rc -eq 1 ]] && grep -qxF 'FAIL the dispatcher rotation is NOT installed (no line tagged csi-spl:dispatch-rotate)' "$T/o" &&
  pass "10. check: no rotation line -> rc 1, FAIL NOT installed" || fail "10. check no line: rc=$rc $(cat "$T/o")"
cp "$T/crontab.ok" "$T/crontab"; chmod -x "$SRC/csi-spl-orc/src/bash/scripts/dispatch-rotate-cron.sh"
cron ROTATE_CRON_ACTION=check >"$T/o" 2>&1; rc=$?
chmod +x "$SRC/csi-spl-orc/src/bash/scripts/dispatch-rotate-cron.sh"
[[ $rc -eq 1 ]] && grep -qxF "FAIL the line names a script that is gone or not executable: $SRC/csi-spl-orc/src/bash/scripts/dispatch-rotate-cron.sh" "$T/o" &&
  pass "10. check: the line's script not executable -> rc 1, FAIL the line names a script" || fail "10. check script: rc=$rc $(cat "$T/o")"
grep -v '# csi-spl:dispatch-heal$' "$T/crontab.ok" >"$T/crontab"
cron ROTATE_CRON_ACTION=check ROTATE_HEAL_CRON_EVERY=3 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 1 ]] && grep -qxF 'FAIL the dispatcher heal is NOT installed (no line tagged csi-spl:dispatch-heal)' "$T/o" &&
  pass "10. check: heal line dropped by hand, ROTATE_HEAL_CRON_EVERY=3 -> rc 1, FAIL heal NOT installed" || fail "10. check heal: rc=$rc $(cat "$T/o")"
cp "$T/crontab.ok" "$T/crontab"
# r76-02: no override -> the log dir is spl_var_app_subdir's <SPL_VAR_APP_DIR>/dispatch-rotate
cron ROTATE_CRON_LOG_DIR= SPL_VAR_APP_DIR="$T/var" >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && ! -e "$T/var" ]] && cmp -s "$T/crontab" "$T/crontab.ok" &&
  grep -qF ">> $T/var/dispatch-rotate/cron.out 2>&1 # csi-spl:dispatch-rotate" "$T/o" &&
  grep -qF "cron-no-stack.sh $T/var/dispatch-rotate/heal.lock " "$T/o" &&
  grep -qF ">> $T/var/dispatch-rotate/heal.out 2>&1 # csi-spl:dispatch-heal" "$T/o" &&
  pass "10. no ROTATE_CRON_LOG_DIR: the dry run's lines log to \$SPL_VAR_APP_DIR/dispatch-rotate, nothing created" ||
  fail "10. default log dir: rc=$rc $(cat "$T/o")"
cron CRON_REMOVE=1 DRY_RUN=0 >/dev/null 2>&1
! grep -q 'dispatch-rotate' "$T/crontab" && grep -q 'orch-rotate' "$T/crontab" && pass "10. CRON_REMOVE=1 takes only its line (FR-092)" || fail "10. remove: $(cat "$T/crontab")"
cron DRY_RUN=0 >/dev/null 2>&1
hwant="1-59/3 * * * * $SRC/csi-spl-orc/src/bash/scripts/cron-no-stack.sh $T/log/heal.lock $SRC/csi-spl-orc/src/bash/scripts/dispatch-rotate-cron.sh --heal >> $T/log/heal.out 2>&1 # csi-spl:dispatch-heal"
grep -qxF "$hwant" "$T/crontab" && [[ "$(grep -c '# csi-spl:dispatch-heal$' "$T/crontab")" == 1 ]] &&
  pass "10. the heal line: every 3 min, never at :15 or :45 (one lock), idempotent" || fail "10. heal line: $(cat "$T/crontab")"
cron DRY_RUN=0 ROTATE_CRON_MINUTE=0 ROTATE_HEAL_CRON_EVERY=5 >/dev/null 2>&1
grep -q '^1-59/5 .* --heal >> .* # csi-spl:dispatch-heal$' "$T/crontab" && [[ "$(grep -c '# csi-spl:dispatch-heal$' "$T/crontab")" == 1 ]] &&
  pass "10. ROTATE_HEAL_CRON_EVERY=5 at :00 -> 1-59/5, replaced in place" || fail "10. every 5: $(cat "$T/crontab")"
cron DRY_RUN=0 ROTATE_HEAL_CRON_EVERY=2 >/dev/null 2>&1
grep -q '^0-59/2 .* --heal >> .* # csi-spl:dispatch-heal$' "$T/crontab" &&
  pass "10. ROTATE_HEAL_CRON_EVERY=2 at :15/:45 -> 0-59/2, off both rotation minutes" || fail "10. every 2: $(cat "$T/crontab")"
cron DRY_RUN=0 ROTATE_CRON_EVERY=60 >/dev/null 2>&1
grep -q '^15 \* \* \* \* .*dispatch-rotate-cron.sh >> .* # csi-spl:dispatch-rotate$' "$T/crontab" &&
  pass "10. ROTATE_CRON_EVERY=60: once an hour at :15" || fail "10. every 60: $(cat "$T/crontab")"
cron DRY_RUN=0 ROTATE_CRON_EVERY=45 >"$T/o" 2>&1 && fail "10. ROTATE_CRON_EVERY=45 accepted" || pass "10. ROTATE_CRON_EVERY=45 refused"
cron DRY_RUN=0 ROTATE_HEAL_CRON_EVERY=0 >/dev/null 2>&1
! grep -q 'dispatch-heal' "$T/crontab" && grep -q '# csi-spl:dispatch-rotate$' "$T/crontab" &&
  pass "10. ROTATE_HEAL_CRON_EVERY=0 drops only the heal line" || fail "10. every 0: $(cat "$T/crontab")"
cron DRY_RUN=0 ROTATE_HEAL_CRON_EVERY=1 >"$T/o" 2>&1 && fail "10. ROTATE_HEAL_CRON_EVERY=1 accepted" || pass "10. ROTATE_HEAL_CRON_EVERY=1 refused"
cron DRY_RUN=0 >/dev/null 2>&1; cron CRON_REMOVE=1 DRY_RUN=0 >/dev/null 2>&1
! grep -q 'dispatch-' "$T/crontab" && grep -q 'orch-rotate' "$T/crontab" && pass "10. CRON_REMOVE=1 takes the heal line too" || fail "10. remove heal: $(cat "$T/crontab")"
printf '#!/usr/bin/env bash\necho "run $* ROTATE_CMD=$ROTATE_CMD DRY_RUN=$DRY_RUN"\n' >"$SRC/csi-spl-orc/run"; chmod +x "$SRC/csi-spl-orc/run"
bash "$SRC/csi-spl-orc/src/bash/scripts/dispatch-rotate-cron.sh" --heal >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 ]] && grep -q 'run -a do_spl_dispatch_rotate ROTATE_CMD=heal DRY_RUN=0' "$T/o" && grep -q 'START dispatcher heal' "$T/o" &&
  grep -A2 'ROTATE_CMD=heal' "$T/o" | grep 'run -a do_spl_dispatch_rotate ROTATE_CMD=age DRY_RUN=0' >/dev/null &&
  pass "10. the cron script --heal runs ROTATE_CMD=heal DRY_RUN=0, then ROTATE_CMD=age" || fail "10. --heal: rc=$rc $(cat "$T/o")"
bash "$SRC/csi-spl-orc/src/bash/scripts/dispatch-rotate-cron.sh" >"$T/o" 2>&1
grep -q 'ROTATE_CMD=auto DRY_RUN=0' "$T/o" && ! grep -q 'ROTATE_CMD=age' "$T/o" && pass "10. ... and without it the rotation (ROTATE_CMD=auto)" || fail "10. auto: $(cat "$T/o")"
ROTATE_CRON_TOOLS=no-such-tool-x bash "$SRC/csi-spl-orc/src/bash/scripts/dispatch-rotate-cron.sh" --check-tools >"$T/o" 2>&1
[[ $? -eq 3 ]] && grep -q 'no-such-tool-x' "$T/o" && pass "10. the cron script names a missing tool (exit 3)" || fail "10. tools: $(cat "$T/o")"

# --- 11. ROTATE_CMD=heal ------------------------------------------------------------------------
heal() { act DRY_RUN=0 ROTATE_CMD=heal ROTATE_HEAL_CONFIRM=0 "$@"; }
nsetup() { local n; n="$(grep -c '^do_spl_dispatch_setup ' "$T/run.log" 2>/dev/null)"; echo "${n:-0}"; }
world; rm -rf "$T/proc/103"
heal >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && -d "$T/proc/203" && -d "$T/proc/102" && "$(nsetup)" == 1 ]] &&
  grep -qE '^[0-9T:-]+Z [0-9]{8}T[0-9]{4}Z-master HEAL WAIT no live process: c-903 ' "$D/rotate.log" &&
  grep -qE '^[0-9T:-]+Z [0-9]{8}T[0-9]{4}Z-master HEAL OK running again: c-903$' "$D/rotate.log" &&
  pass "11. dead failover: healed, HEAL WAIT + OK in rotate.log (the rotation's format)" || fail "11. dead: rc=$rc $(cat "$T/o") $(cat "$D/rotate.log" 2>&1)"
[[ ! -e "$T/spawn.log" && ! -e "$D/rotate.hold" && ! -e "$D/rotate.dispatch.last" && "$(holder)" == c-902 && ! -e "$T/tmux/log" ]] &&
  pass "11. ... and nothing rotated: no spawn, hold, rename or .last, the lease kept" || fail "11. rotated: $(ls "$D")"
world; rm -rf "$T/proc/102"
heal >"$T/o" 2>&1
grep -q 'HEAL WAIT no live process: c-902 ' "$D/rotate.log" && grep -q 'DISPATCH_MASTER=c-902' "$T/run.log" &&
  pass "11. dead master: do_spl_dispatch_setup runs for it" || fail "11. master: $(cat "$T/o")"
world
heal >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && "$(nsetup)" == 0 && ! -e "$D/rotate.log" ]] && grep -q ' HEAL SKIP both alive' "$T/o" &&
  pass "11. both alive: untouched, nothing in rotate.log" || fail "11. alive: rc=$rc $(cat "$T/o")"
world; printf 'idle\n❯ \nUsage limit reached · resets 7:20am\n' >"$T/tmux/screen.%2"
heal LEASE_PANE_CMD="$T/bin/footer" >"$T/o" 2>&1
[[ "$(nsetup)" == 0 && -d "$T/proc/102" && ! -e "$T/proc/202" ]] && grep -q ' HEAL SKIP both alive' "$T/o" &&
  pass "11. a live master on a usage-limit pane: untouched (no second process on its id)" || fail "11. stalled: $(cat "$T/o")"
world; rm -rf "$T/proc/103" "$T/at-sleep.ran"
echo 'command sleep 0.2; "$T/bin/proc" 103 c-903 7200' >"$T/at-sleep.3"
heal ROTATE_HEAL_CONFIRM=3 >"$T/o" 2>&1
[[ "$(nsetup)" == 0 && ! -d "$T/proc/203" && -e "$T/at-sleep.ran" && ! -e "$T/at-sleep.3" && ! -e "$T/hook-fail.log" ]] && grep -q ' HEAL SKIP back within 3s' "$T/o" &&
  pass "11. dead at one look, back within ROTATE_HEAL_CONFIRM: untouched" || fail "11. confirm: $(cat "$T/hook-fail.log" "$T/o" 2>&1)"
# control (N2): a failing hook line before the good one reads as a hook failure
world; rm -rf "$T/proc/103" "$T/at-sleep.ran"
echo 'false; "$T/bin/proc" 103 c-903 7200' >"$T/at-sleep.3"
heal ROTATE_HEAL_CONFIRM=3 >"$T/o" 2>&1
grep -qx 'HOOK FAIL at-sleep.3 exit 1' "$T/hook-fail.log" 2>/dev/null && ! grep -q ERRTRAP "$T/o" &&
  pass "11. control: a hook's failing line is a HOOK FAIL, not a stray or a silent no-op" || fail "11. hook control: $(cat "$T/hook-fail.log" "$T/o" 2>&1)"
rm -f "$T/at-sleep.3"
world; rm -rf "$T/proc/103"
rm -f "$T/setup.in" "$T/setup.go"
heal SETUP_HOLD=1 >"$T/o1" 2>&1 & h1=$!
"$T/bin/waitfor" "$T/setup.in"; heal >"$T/o2" 2>&1; touch "$T/setup.go"; wait "$h1"
[[ "$(nsetup)" == 1 && "$(grep -c 'HEAL OK' "$D/rotate.log")" == 1 ]] && grep -q ' HEAL SKIP locked' "$T/o2" &&
  pass "11. two heals at once: one heals, the other SKIP locked" || fail "11. concurrent: $(nsetup) $(cat "$T/o1" "$T/o2")"
world; rm -rf "$T/proc/103"; lockhold
heal >"$T/o" 2>&1; unlock
[[ "$(nsetup)" == 0 ]] && grep -q ' HEAL SKIP locked' "$T/o" && pass "11. a rotation holding the lock: no heal" || fail "11. rotation lock: $(cat "$T/o")"
world; rm -rf "$T/proc/103"; printf 'ROTATE_RID=20261002T1100Z-master\nROTATE_PHASE=ACK\n' >"$D/rotate.dispatch.ctx"
heal >"$T/o" 2>&1
[[ "$(nsetup)" == 0 ]] && grep -q ' HEAL SKIP rotation 20261002T1100Z-master in flight at ACK' "$T/o" &&
  pass "11. a rotation in flight (ctx): no heal" || fail "11. in flight: $(cat "$T/o")"
# SPL-9702: the same stale orch state holds no heal off; a fresh one does
world; rm -rf "$T/proc/103"; orch_state 2400 2390; heal >"$T/o" 2>&1
[[ "$(nsetup)" == 1 ]] && grep -q ' HEAL NOTE orch rotation 20261227T0205Z-orch at QUIESCE is not in flight' "$T/o" && ! grep -q ERRTRAP "$T/o" &&
  pass "11. an orch state from before the boot: the dead failover is healed (SPL-9702)" || fail "11. preboot: $(cat "$T/o")"
world; rm -rf "$T/proc/103"; orch_state 60 2390; heal >"$T/o" 2>&1; rm -f "$T/proc/stat"
[[ "$(nsetup)" == 0 ]] && grep -q ' HEAL SKIP orch-busy' "$T/o" &&
  pass "11. CONTROL: an orch rotation in flight since the boot: no heal" || fail "11. orch in flight: $(cat "$T/o")"
world; rm -rf "$T/proc/103"; echo 'ROTATE_HEAL=0' >"$D/rotate.conf"
heal >"$T/o" 2>&1; rm -f "$D/rotate.conf"
[[ "$(nsetup)" == 0 ]] && grep -q ' HEAL SKIP disabled' "$T/o" && pass "11. rotate.conf ROTATE_HEAL=0: off" || fail "11. off: $(cat "$T/o")"
world; rm -rf "$T/proc/103"
act ROTATE_CMD=heal ROTATE_HEAL_CONFIRM=0 >"$T/o" 2>&1
[[ "$(nsetup)" == 0 && ! -e "$D/rotate.log" ]] && grep -q ' HEAL PLAN do_spl_dispatch_setup spawns: c-903' "$T/o" &&
  pass "11. dry run: HEAL PLAN, nothing spawned or logged" || fail "11. dry: $(cat "$T/o")"
! grep -q ERRTRAP "$T/o" "$T/o1" "$T/o2" && pass "11. no stray failing command under the ERR trap" || fail "11. ERRTRAP"

# --- 12. RELEASE on a standby box (20261006T1315Z-master on sat) ---------------------------------
# the live shape: RETIRE OK (old 102 gone, new 2902 alive), the ctx at RELEASE,
# the fleet lease moved to another machine mid-rotation
at_release() {  # <lease holder>
  world; echo 'LEASE_FLEET=main' >>"$D/lease.conf"; echo "$1 $(date +%s)" >"$D/lease"
  rm -rf "$T/proc/102"; "$T/bin/proc" 2902 c-902 0; printf '%%2902\t2902\t$0\tc-902@box\n' >>"$T/tmux/panes"; echo 2902 >"$T/ai.c-902"
  date +%s >"$D/rotate.dispatch.last"
  printf 'ROTATE_RID=20261006T1315Z-master\nROTATE_PHASE=RELEASE\nROTATE_OLD_PID=102\nROTATE_OLD_PANE=%%2\nROTATE_NEW_PID=2902\nROTATE_NEW_PANE=%%2902\n' >"$D/rotate.dispatch.ctx"
}
at_release c-903@box-main
act DRY_RUN=0 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && "$(ctx ROTATE_PHASE)" == DONE ]] && grep -q ' RELEASE SKIP standby (lease c-903@box-main)' "$T/o" &&
  grep -q ' DONE OK fresh c-902 pid 2902; standby (lease c-903@box-main)' "$T/o" &&
  pass "12. the fleet lease on another machine: RELEASE SKIP standby, the ctx ends DONE" || fail "12. standby rc=$rc phase=$(ctx ROTATE_PHASE) $(cat "$T/o")"
! grep -qE '^do_spl_(ask_put|desk_reply) ' "$T/run.log" 2>/dev/null && ! grep -q 'ALERT' "$T/o" && ! grep -q 'ROTATION DONE' "$T/send.log" 2>/dev/null &&
  ! grep -q REFRESH "$T/o" && pass "12. ... no ask, no owner DM, no refresh, no DONE note" || fail "12. alerted: $(cat "$T/run.log" "$T/o" 2>&1)"
act DRY_RUN=0 ROTATE_DISPATCH_MIN_AGE=99999 >"$T/o" 2>&1
! grep -q RESUME "$T/o" && ! grep -q ALERT "$T/o" && pass "12. ... and the next run does not RESUME or alert again" || fail "12. resumed: $(cat "$T/o")"
# control: the lease on THIS machine with the wrong holder still FAILs, and
# the alert names the new pid, never "old session kept" for a retired one
at_release c-903@box-desk
act DRY_RUN=0 >"$T/o" 2>&1; rc=$?
[[ $rc -ne 0 ]] && grep -q ' RELEASE FAIL the lease is still c-903@box-desk' "$T/o" && ! grep -q 'RELEASE SKIP' "$T/o" &&
  grep -q '^do_spl_ask_put .*ASK_SUMMARY=ROTATION FAILED master RELEASE .*old session retired (pid 102); new session: c-902@box-desk pid 2902' "$T/run.log" &&
  ! grep -q 'old session kept' "$T/run.log" &&
  pass "12. control: the lease here on the wrong holder FAILs, the alert names the new pid" || fail "12. control rc=$rc $(cat "$T/o") $(cat "$T/run.log" 2>&1)"
! grep -q ERRTRAP "$T/o" && pass "12. no stray failing command under the ERR trap" || fail "12. ERRTRAP: $(grep ERRTRAP "$T/o")"

# --- 13. the fresh M dies during the F refresh (20261007T0915Z-master) ---------------------
# live: the old c-002's /exit-clean deferred close resolved --agent c-002 to
# the NEW window and killed it at 09:22:21Z, mid-refresh; DONE still logged
# "DONE OK fresh c-002" and told the orchestrator it held the lease
world; echo "2902 c-903" >"$T/spawn.kills.c-903"
act DRY_RUN=0 >"$T/o" 2>&1; rc=$?
rid="$(awk '$3 == "GATE" && $4 == "OK" {print $2}' "$D/rotate.log" | sed -n 1p)"
[[ $rc -ne 0 && ! -d "$T/proc/2902" && "$(ctx ROTATE_PHASE)" == DONE ]] &&
  grep -q " $rid DONE FAIL fresh c-902 pid 2902 gone before DONE (the lease is c-903)" "$T/o" && ! grep -q " $rid DONE OK" "$T/o" &&
  pass "13. the fresh M gone at DONE: DONE FAIL names the pid and the lease, the ctx ends DONE" || fail "13. rc=$rc phase=$(ctx ROTATE_PHASE) $(cat "$T/o")"
grep -q "send c-900 -> c-900 result dispatch-rotate-$rid .*ROTATION DONE $rid on box-desk, NOT healthy: the fresh c-902 pid 2902 gone" "$T/send.log" &&
  ! grep -q 'holds the dispatch lease' "$T/send.log" &&
  pass "13. ... the orchestrator is told NOT healthy, never 'holds the dispatch lease'" || fail "13. note: $(grep ROTATION "$T/send.log")"
act DRY_RUN=0 >"$T/o" 2>&1
! grep -q RESUME "$T/o" && pass "13. ... and the next run does not RESUME" || fail "13. resumed: $(cat "$T/o")"
# alive, but the lease left it during the refresh: DONE WAIT, not OK
world; echo "0 c-903" >"$T/spawn.kills.c-903"
act DRY_RUN=0 >"$T/o" 2>&1; rc=$?
[[ $rc -ne 0 && -d "$T/proc/2902" ]] && grep -q ' DONE WAIT fresh c-902 pid 2902 alive, but the lease is c-903' "$T/o" &&
  pass "13. the fresh M alive but off the lease: DONE WAIT, not OK" || fail "13. lease: rc=$rc $(cat "$T/o")"
! grep -q ERRTRAP "$T/o" && pass "13. no stray failing command under the ERR trap" || fail "13. ERRTRAP: $(grep ERRTRAP "$T/o")"

# --- 14. a dialog on the fresh M fails the start at once -------------------------------------
world; printf '  Settings Warning\n  ❯ 1. Continue\n    2. Fix with Claude\n' >"$T/tmux/screen.%2902"
rm -f "$T/vclock"
t0=$SECONDS; act DRY_RUN=0 ROTATE_ACK_TIMEOUT=30 >"$T/o" 2>&1; rc=$?
took=$(( SECONDS - t0 + $(awk '{s += $1} END {print int(s / 1000)}' "$T/vclock" 2>/dev/null || echo 0) ))
[[ $rc -ne 0 && $took -lt 25 ]] && grep -q " FAIL FAIL SPAWN: the new session in %2902 is stopped on a 'Settings Warning' dialog" "$T/o" &&
  ! grep -q ' ACK WAIT ' "$T/o" && pass "14. Settings Warning on the fresh M: FAIL SPAWN at once (${took}s, ack window 30s), named" ||
  fail "14. rc=$rc took=${took}s $(cat "$T/o")"
[[ -d "$T/proc/102" && "$(holder)" == c-902 && ! -e "$D/rotate.hold" ]] && grep -qx 'kill %2902' "$T/tmux/log" &&
  grep -q "^do_spl_ask_put .*ASK_FROM=c-902 .*ASK_SUMMARY=ROTATION FAILED master SPAWN the new session in %2902 is stopped on a 'Settings Warning'" "$T/run.log" &&
  grep -q '^do_spl_fleet_notice .*DESK_TO=\( \|$\)' "$T/run.log" &&
  pass "14. ... the old M keeps the role and the lease, the new window closed, ALERT = ask + owner DM" || fail "14. after: $(cat "$T/run.log") $(cat "$T/tmux/log")"
! grep -qE '^keys %2902 (Enter|1)$' "$T/tmux/log" && pass "14. ... nothing answered the dialog (no Enter, no 1)" || fail "14. keys: $(grep '%2902' "$T/tmux/log")"
world; act DRY_RUN=0 >"$T/o" 2>&1
! grep -q 'FAIL SPAWN' "$T/o" && grep -q ' ACK OK acked by pid 2902' "$T/o" &&
  pass "14. control: a plain screen on the fresh M is not failed at SPAWN" || fail "14. control: $(cat "$T/o")"

# --- 14b. auth/login in the shared-credential refresh gap (SPL-6615) -----------------------
# live 20261126T1245Z-master: FAIL SPAWN on 'auth/login' in %9200; the two
# boxes' shared credential was wiped by the losing refresh (expiresAt 0) and
# healed by the login check within a minute. The credential stub: each stat
# prints the first line of cred.stat and drops it while more follow; a probe
# prints cred.probe ("ok ok" when absent) and logs the call; an ok probe runs
# cred.onok once (the healed login: the next session starts on a plain screen
# and acks).
cat >"$T/bin/cred" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  stat) head -1 "$T/cred.stat"; if [ "$(wc -l <"$T/cred.stat")" -gt 1 ]; then sed -i 1d "$T/cred.stat"; fi ;;
  probe) echo probe >>"$T/cred.log"; v="$(cat "$T/cred.probe" 2>/dev/null || echo 'ok ok')"; echo "$v"
    case "$v" in ok*) if [ -f "$T/cred.onok" ]; then mv "$T/cred.onok" "$T/cred.onok.ran"; bash "$T/cred.onok.ran"; fi ;; esac ;;
esac
EOF
chmod +x "$T/bin/cred"
login_gap() {  # login_gap <stat line>...: the fresh M on 'auth/login', no ack from it
  world; rm -f "$T/cred."*; printf '%s\n' "$@" >"$T/cred.stat"
  printf '  Not logged in · Please run /login\n' >"$T/tmux/screen.%2902"; echo no >"$T/ack.mode.c-902"
  printf 'rm -f "$T/tmux/screen.%%2902"; echo yes >"$T/ack.mode.c-902"\n' >"$T/cred.onok"
}
now=$(date +%s)
# (a) wiped, then restored by the login check: one respawn, DONE OK
login_gap "aaaaaaaaaaaa 0 $now" "bbbbbbbbbbbb 1790000000000 $now"
act DRY_RUN=0 ROTATE_LOGIN_CRED_CMD="$T/bin/cred" >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && "$(grep -c '^spawn claude c-902 ' "$T/spawn.log")" == 2 && "$(grep -c . "$T/cred.log" 2>/dev/null)" == 1 ]] &&
  grep -q " SPAWN WAIT %2902: a 'auth/login' dialog; screen: Not logged in" "$T/o" &&
  grep -q " SPAWN WAIT %2902: auth/login in the login gap (credential aaaaaaaaaaaa expiresAt 0, written [0-9]*s ago)" "$T/o" &&
  grep -q " SPAWN WAIT credential bbbbbbbbbbbb probes ok after [0-9]*s" "$T/o" &&
  grep -q " SPAWN WAIT %2902 (pid 2902) dropped: the login healed, one respawn" "$T/o" &&
  grep -q ' ACK OK acked by pid 2902' "$T/o" && grep -q ' DONE OK fresh c-902' "$T/o" && ! grep -q ' FAIL ' "$T/o" &&
  pass "14b. auth/login in the login gap, the credential restored: dropped, ONE respawn, DONE OK" ||
  fail "14b. gap healed rc=$rc spawns=$(grep -c '^spawn claude c-902 ' "$T/spawn.log") $(cat "$T/o")"
grep -qx 'kill -TERM 2902' "$T/kill.log" && grep -qx 'kill %2902' "$T/tmux/log" && ! grep -qE '^keys %2902 (Enter|1)$' "$T/tmux/log" &&
  ! grep -q '^do_spl_ask_put ' "$T/run.log" 2>/dev/null &&
  pass "14b. ... the parked session signalled, its window closed, nothing typed, no ask" || fail "14b. drop: $(cat "$T/kill.log" "$T/tmux/log" "$T/run.log" 2>&1)"
! grep -q ERRTRAP "$T/o" && pass "14b. no stray failing command under the ERR trap" || fail "14b. ERRTRAP: $(grep ERRTRAP "$T/o")"
# (b) wiped, and it stays wiped: FAIL SPAWN and its ask, as before; no probe of a wiped one
login_gap "aaaaaaaaaaaa 0 $now"
act DRY_RUN=0 ROTATE_LOGIN_CRED_CMD="$T/bin/cred" ROTATE_LOGIN_RACE_WAIT=5 >"$T/o" 2>&1; rc=$?
[[ $rc -ne 0 && "$(grep -c '^spawn claude c-902 ' "$T/spawn.log")" == 1 && ! -e "$T/cred.log" ]] &&
  grep -q " FAIL FAIL SPAWN: the new session in %2902 is stopped on a 'auth/login' dialog" "$T/o" &&
  grep -q " SPAWN WAIT %2902: no credential probed ok within 5s (now aaaaaaaaaaaa expiresAt 0): the start fails" "$T/o" &&
  grep -q "^do_spl_ask_put .*ASK_FROM=c-902 .*ASK_SUMMARY=ROTATION FAILED master SPAWN the new session in %2902 is stopped on a 'auth/login'" "$T/run.log" &&
  [[ -d "$T/proc/102" && "$(holder)" == c-902 ]] &&
  pass "14b. auth/login, the credential stays wiped: FAIL SPAWN + ask, one spawn, the old M keeps the role" ||
  fail "14b. stays wiped rc=$rc $(cat "$T/o") $(cat "$T/run.log" 2>&1)"
# control: auth/login on an old live credential is no gap: FAIL at once, one spawn, no probe
login_gap "cccccccccccc 1790000000000 $(( now - 3600 ))"
act DRY_RUN=0 ROTATE_LOGIN_CRED_CMD="$T/bin/cred" >"$T/o" 2>&1; rc=$?
[[ $rc -ne 0 && "$(grep -c '^spawn claude c-902 ' "$T/spawn.log")" == 1 && ! -e "$T/cred.log" ]] &&
  grep -q " SPAWN WAIT %2902: auth/login, credential cccccccccccc expiresAt 1790000000000 written 36[0-9][0-9]s ago: not the login gap" "$T/o" &&
  grep -q " FAIL FAIL SPAWN: the new session in %2902 is stopped on a 'auth/login' dialog" "$T/o" &&
  pass "14b. control: auth/login on an hour-old live credential: no wait, no respawn, FAIL SPAWN" || fail "14b. control rc=$rc $(cat "$T/o")"
! grep -q ERRTRAP "$T/o" && pass "14b. control: no stray failing command under the ERR trap" || fail "14b. ERRTRAP: $(grep ERRTRAP "$T/o")"
rm -f "$T/cred."*

# --- 15. recovered -------------------------------------------------------------------------
world; rm -f "$T/run2.log"; mkdir -p "$S/c-902/lifetime"
echo "0e5a2c1b-1111-4222-8333-944455556666 20261007T1715Z-master ACK" >"$S/c-902/lifetime/alerts.open"
act DRY_RUN=0 >"$T/o" 2>&1
rid="$(awk '$3 == "GATE" && $4 == "OK" {print $2}' "$D/rotate.log" | sed -n 1p)"
grep -q "^do_spl_ask_close ASK_ID=0e5a2c1b-1111-4222-8333-944455556666 ASK_STATE=done .*BODY=c-902@box-desk recovered at [0-9T:-]*Z by rotation $rid, now pid 2902\$" "$T/run2.log" &&
  grep -q "^do_spl_fleet_notice ASK_ID= ASK_STATE= DESK_TASK= DESK_KIND=note BODY=c-902@box-desk recovered at [0-9T:-]*Z by rotation $rid, now pid 2902\$" "$T/run2.log" &&
  [[ "$(grep -c 'recovered at' "$T/run2.log")" == 2 && ! -e "$S/c-902/lifetime/alerts.open" ]] &&
  grep -q " $rid RECOVERED OK ask 0e5a2c1b of 20261007T1715Z-master closed" "$D/rotate.log" &&
  pass "15. an open alert + an ACK OK: the ask closed, one recovered line to the owner on its thread, the file gone" || fail "15. $(cat "$T/run2.log") $(grep RECOVERED "$D/rotate.log")"
# SPL-1890: exit 3 = the orchestrator closed the ask first (6 of 6 live
# "RECOVERED FAIL" lines, 10-11..10-14): OK "already closed", not FAIL;
# control: any other exit is still a FAIL, with its code
for want in "3:RECOVERED OK ask 0e5a2c1b of 20261007T1715Z-master was already closed: c-902@box-desk recovered" \
            "1:RECOVERED FAIL ask 0e5a2c1b of 20261007T1715Z-master: do_spl_ask_close failed, exit 1 (c-902@box-desk recovered"; do
  world; rm -f "$T/run2.log"; mkdir -p "$S/c-902/lifetime"; echo "${want%%:*}" >"$T/askclose.rc"
  echo "0e5a2c1b-1111-4222-8333-944455556666 20261007T1715Z-master ACK" >"$S/c-902/lifetime/alerts.open"
  act DRY_RUN=0 >"$T/o" 2>&1
  grep -q " RECOVERED ${want#*:RECOVERED }" "$D/rotate.log" && [[ "$(grep -c 'recovered at' "$T/run2.log")" == 2 ]] &&
    pass "15. ask close exit ${want%%:*}: '${want#*:}'" || fail "15. ask close exit ${want%%:*}: $(grep RECOVERED "$D/rotate.log")"
done
rm -f "$T/askclose.rc"
world; rm -f "$T/run2.log"; act DRY_RUN=0 >"$T/o" 2>&1
! grep -q 'do_spl_ask_close\|recovered at' "$T/run2.log" && ! grep -q RECOVERED "$D/rotate.log" &&
  pass "15. control: no open alert, no ask close and no line" || fail "15. control: $(cat "$T/run2.log")"
# a failed rotation's alert is recorded for the next healthy start
world; echo no >"$T/ack.mode.c-902"; act DRY_RUN=0 ROTATE_ACK_TIMEOUT=2 >"$T/o" 2>&1
grep -qE '^[0-9a-f-]{36} [0-9]{8}T[0-9]{4}Z-master ACK$' "$S/c-902/lifetime/alerts.open" &&
  pass "15. a FAIL alert is recorded in <id>/lifetime/alerts.open" || fail "15. alerts.open: $(cat "$S/c-902/lifetime/alerts.open" 2>&1)"
! grep -q ERRTRAP "$T/o" && pass "15. no stray failing command under the ERR trap" || fail "15. ERRTRAP: $(grep ERRTRAP "$T/o")"

# --- 16. the seed's workspace list is generated --------------------------------------------
seedws() { sed -n 's/.*in every workspace: \([^.]*\)\. Posts arrive.*/\1/p' "$D/handoff/$1-c-902.seed.md"; }
rid1() { awk '$3 == "GATE" && $4 == "OK" {print $2}' "$D/rotate.log" | sed -n 1p; }
pin() { mkdir -p "$T/state/desk/$1/$2"; echo pinned >"$T/state/desk/$1/$2/pinned"; }
cp "$D/briefs/brief-dispatcher-c-902.md" "$T/brief.keep"
echo "- **Web UI**: you have a desk (DESK_AGENT=c-902) in every workspace: csi-rel, t1. Posts arrive as spool messages." \
  >"$D/briefs/brief-dispatcher-c-902.md"
world; act DRY_RUN=0 >"$T/o" 2>&1; rid="$(rid1)"
[[ "$(seedws "$rid")" == "csi-rel, t1" ]] &&
  pass "16. control: no pinned desk under the state dir -> the brief's own list stays" || fail "16. control: '$(seedws "$rid")'"
for w in csi-rel dsk-b t1 e2e; do pin "$w" box-desk; done; pin other-box-only sat
world; act DRY_RUN=0 >"$T/o" 2>&1; rid="$(rid1)"
[[ "$(seedws "$rid")" == "csi-rel, dsk-b, t1" ]] &&
  pass "16. the seed lists every pinned desk of this box (dsk-b in), not the brief's stale list; e2e and other-box left out" ||
  fail "16. seed list: '$(seedws "$rid")'"
pin zeta-new box-desk
world; act DRY_RUN=0 >"$T/o" 2>&1; rid="$(rid1)"
[[ "$(seedws "$rid")" == "csi-rel, dsk-b, t1, zeta-new" ]] &&
  pass "16. a desk pinned after the last rotation is in the next seed, no code change" || fail "16. new desk: '$(seedws "$rid")'"
cp "$T/brief.keep" "$D/briefs/brief-dispatcher-c-902.md"; rm -rf "$T/state"

# --- 17. T-ROLE-VENDOR: ROTATE_ROLE_VENDOR names the seats' vendor ---------------------------
# owner HUM-10 (t1 ee1e58d5, msgs f93e7f2a, c43b98f1): Grok as orchestrator
# and dispatcher for a test, through the orch rotation's guards
GROK='pick=grok launcher=/grok-spawn kind=orchestration reason=grok is the main'
world; echo "$GROK" >"$T/mix.out"
act ROTATE_ROLE_VENDOR=grok ROTATE_LEASE_KINDS="claude grok" >"$T/o" 2>&1
grep -q " SPAWN PLAN rename %2 .*; $T/bin/spawn grok c-902 .*; vendor: ROTATE_ROLE_VENDOR=grok: grok" "$T/o" &&
  grep -q " REFRESH PLAN .*c-903 (pid 103, .*) the same way, no hold; $T/bin/spawn grok" "$T/o" &&
  grep -qx 'LANE_MIX_KIND=orchestration LANE_MIX_SPLIT_KIND=claude=0 grok=100 agy=0 qwen=0 mistral=0 backup=claude' "$T/mix.log" &&
  pass "17. ROTATE_ROLE_VENDOR=grok: the SPAWN plan names grok for the master and the failover" || fail "17. plan: $(grep -E 'SPAWN PLAN|REFRESH PLAN' "$T/o"; cat "$T/mix.log" 2>&1)"
world; echo "$GROK" >"$T/mix.out"; echo 'ROTATE_ROLE_VENDOR=grok' >"$D/rotate.conf"
act ROTATE_LEASE_KINDS="claude grok" >"$T/o" 2>&1
grep -q " SPAWN PLAN rename %2 .*; $T/bin/spawn grok c-902 .*vendor: ROTATE_ROLE_VENDOR=grok: grok" "$T/o" &&
  pass "17. ROTATE_ROLE_VENDOR=grok read from rotate.conf: grok" || fail "17. rotate.conf: $(grep 'SPAWN PLAN' "$T/o")"
world; act ROTATE_ROLE_VENDOR= >"$T/o" 2>&1
grep -q " SPAWN PLAN rename %2 -> c-902-[0-9]*Z-retiring; $T/bin/spawn claude c-902 <seed: brief + rotation line> (SPAWN_REUSE_ID=1), the ACK-COMMAND in its first prompt (<rid>-<id>.head.md); adopt; a task on dispatch-rotate-[0-9TZ]*-master in its inbox\$" "$T/o" &&
  grep -q " REFRESH PLAN .*c-903 (pid 103, [0-9]*s old) the same way, no hold\$" "$T/o" && [[ ! -e "$T/mix.log" ]] &&
  pass "17. ROTATE_ROLE_VENDOR empty: today's lines, lane-mix not asked" || fail "17. empty: $(grep -E 'SPAWN PLAN|REFRESH PLAN' "$T/o")"
world; printf 'grok      100%%        0%%     0%%     0 no   skip (no grok cli); share to claude\npick=claude launcher=/claude-spawn kind=orchestration reason=claude under\n' >"$T/mix.out"
act ROTATE_ROLE_VENDOR=grok ROTATE_LEASE_KINDS="claude grok" >"$T/o" 2>&1
grep -q " SPAWN PLAN .*; $T/bin/spawn claude c-902 .*vendor: ROTATE_ROLE_VENDOR=grok, but no grok cli: claude" "$T/o" &&
  pass "17. ROTATE_ROLE_VENDOR=grok with no grok CLI: claude, the reason named" || fail "17. no cli: $(grep 'SPAWN PLAN' "$T/o")"
world; echo "$GROK" >"$T/mix.out"
act ROTATE_ROLE_VENDOR=grok ROTATE_LEASE_KINDS="claude" >"$T/o" 2>&1
grep -q " SPAWN PLAN .*; $T/bin/spawn claude c-902 .*ROTATE_ROLE_VENDOR=grok, but the fleet lease does not count a grok process as the holder: claude" "$T/o" &&
  pass "17. ROTATE_ROLE_VENDOR=grok, a lease that counts only claude: claude" || fail "17. lease guard: $(grep 'SPAWN PLAN' "$T/o")"
world; echo "$GROK" >"$T/mix.out"
act DRY_RUN=0 ROTATE_ROLE_VENDOR=grok ROTATE_LEASE_KINDS="claude grok" >"$T/o" 2>&1; rc=$?
rid="$(awk '$3 == "GATE" && $4 == "OK" {print $2}' "$D/rotate.log" | sed -n 1p)"; frid="${rid%-master}-failover"
[[ $rc -eq 0 && "$(cat "$T/proc/2902/comm" 2>/dev/null)" == grok && "$(cat "$T/proc/2903/comm" 2>/dev/null)" == grok && ! -d "$T/proc/102" && ! -d "$T/proc/103" ]] &&
  grep -q "^spawn grok c-902 " "$T/spawn.log" && grep -q "^spawn grok c-903 " "$T/spawn.log" && grep -q " $rid DONE OK fresh c-902" "$T/o" &&
  grep -q "send c-902 -> c-902 result dispatch-rotate-$rid .*ACK rotation $rid: c-902 pid 2902" "$T/send.log" &&
  grep -q "send c-903 -> c-903 result dispatch-rotate-$frid .*ACK rotation $frid: c-903 pid 2903" "$T/send.log" && [[ "$(holder)" == c-902 ]] &&
  pass "17. ROTATE_ROLE_VENDOR=grok: grok M and F ack from their first prompt, M holds the lease ($rid)" || fail "17. happy rc=$rc $(cat "$T/o") $(cat "$T/ack.out" 2>/dev/null)"
world; echo "$GROK" >"$T/mix.out"; echo no >"$T/ack.mode.c-902"
act DRY_RUN=0 ROTATE_ROLE_VENDOR=grok ROTATE_LEASE_KINDS="claude grok" ROTATE_ACK_TIMEOUT=2 >"$T/o" 2>&1; rc=$?
[[ $rc -ne 0 && -d "$T/proc/102" && ! -d "$T/proc/2902" && "$(holder)" == c-902 && ! -e "$D/rotate.hold" ]] && grep -q "^spawn grok c-902 " "$T/spawn.log" &&
  grep -q ' FAIL FAIL ACK: no ack within 2s; the old session (pid 102) keeps the role' "$T/o" &&
  pass "17. ROTATE_ROLE_VENDOR=grok, no ack: the grok M closed, the old claude M keeps the role and the lease" || fail "17. no-ack rc=$rc $(grep -E 'FAIL|ACK' "$T/o"; ls "$T/proc")"
! grep -q ERRTRAP "$T/o" && pass "17. no stray failing command under the ERR trap" || fail "17. ERRTRAP: $(grep ERRTRAP "$T/o")"

# --- 18. T-ROLE-ID-FOLLOWS-VENDOR (SPL-1685): the seats take their vendor's letter ------------
# w18 <letter> <letter of the live dirs>: the seats as <l>-002 / <l>-003 (pids 102, 103)
w18() {
  world; rm -rf "$S/c-90"* "$S"/[acgmq]-00[23] "$D/briefs/brief-dispatcher-"[acgmq]-00*
  printf 'LEASE_MASTER=%s-002\nLEASE_FAILOVER=%s-003\nLEASE_ORCH=c-900\nLEASE_ENV=prd\nLEASE_TENANT=t1\nASKS_OWNER=HUM-10\n' "$1" "$1" >"$D/lease.conf"
  for n in 002 003; do mkdir -p "$S/$1-$n/inbox" "$S/$1-$n/outbox" "$S/$1-$n/archive"; echo "brief of c-$n: read your inbox" >"$D/briefs/brief-dispatcher-c-$n.md"; done
  rm -rf "$T/proc/"[0-9]*; "$T/bin/proc" 102 "$1-002" 7200; "$T/bin/proc" 103 "$1-003" 7200
  printf '%%2\t102\t$0\t%s-002@box > dispatcher\n%%3\t103\t$0\t%s-003@box > dispatcher\n' "$1" "$1" >"$T/tmux/panes"
  echo "$1-002 $(date +%s)" >"$D/lease"
  echo '{"v":1,"msg_id":"m1","ts":"2026-10-02T05:10:00Z","from":"HUM-10","to":"'"$1"'-002","kind":"msg","task_id":"t-owner","body":"owner asks for X"}' >"$S/$1-002/inbox/m1.json"
}
V18=(ROTATE_ROLE_ID_FOLLOWS_VENDOR=1 ROTATE_LEASE_KINDS="claude grok" ROTATE_SWITCH_DESK_ENVS=)
w18 c; echo 'pick=grok reason=grok is the main' >"$T/mix.out"
act "${V18[@]}" ROTATE_ROLE_VENDOR=grok >"$T/o" 2>&1
grep -q " SWITCH PLAN c-002 -> g-002: the grok successor takes its vendor's id" "$T/o" && [[ ! -e "$S/g-002" ]] &&
  pass "18. dry run: plans c-002 -> g-002, moves nothing" || fail "18. dry: $(grep PLAN "$T/o")"
act DRY_RUN=0 "${V18[@]}" ROTATE_ROLE_VENDOR=grok >"$T/o" 2>&1; rc=$?
rid="$(awk '$3 == "GATE" && $4 == "OK" {print $2}' "$D/rotate.log" | sed -n 1p)"
[[ $rc -eq 0 ]] && grep -q " $rid DONE OK fresh g-002" "$T/o" && grep -qx 'LEASE_MASTER=g-002' "$D/lease.conf" && grep -qx 'LEASE_FAILOVER=g-003' "$D/lease.conf" &&
  [[ "$(holder)" == g-002 && ! -e "$D/rotate.hold" && -d "$T/proc/2002" && -d "$T/proc/2003" ]] &&
  pass "18. c-002 -> g-002, c-003 -> g-003: lease.conf follows, the lease is back on g-002 ($rid)" || fail "18. rc=$rc $(cat "$T/o") $(cat "$T/ack.out" 2>/dev/null); conf: $(cat "$D/lease.conf"); lease $(cat "$D/lease")"
grep -q "^spawn grok g-002 " "$T/spawn.log" && grep -q "^spawn grok g-003 " "$T/spawn.log" && grep -q 'brief of g-002: read your inbox' "$D/handoff/$rid-c-002.seed.md" &&
  ! grep -q 'c-002' "$D/handoff/$rid-c-002.seed.md" &&
  pass "18. the successors start as g-002 / g-003; the seed names only g-002" || fail "18. spawn/seed: $(cat "$T/spawn.log"; cat "$D/handoff/$rid-c-002.seed.md")"
[[ ! -e "$S/c-002" && ! -e "$S/c-003" && -f "$S/g-002/inbox/m1.json" ]] &&
  pass "18. no letter link (SPL-4031; mail to c-002 reaches g-002: test-role-seat-switch.sh): m1 (before) is in the live inbox" || fail "18. dirs: $(ls -l "$S"; ls "$S/g-002/inbox")"
w18 g; rm -f "$T/mix.out"
printf '#!/usr/bin/env bash\necho "$*" >>"%s/lane-done.log"\n' "$T" >"$T/bin/lane-done"; chmod +x "$T/bin/lane-done"
export ROTATE_LANE_DONE="$T/bin/lane-done"
act DRY_RUN=0 "${V18[@]}" ROTATE_ROLE_VENDOR=claude >"$T/o" 2>&1; rc=$?
rid="$(awk '$3 == "GATE" && $4 == "OK" {print $2}' "$D/rotate.log" | sed -n 1p)"
[[ $rc -eq 0 ]] && grep -qx 'LEASE_MASTER=c-002' "$D/lease.conf" && [[ "$(holder)" == c-002 && ! -e "$S/g-002" ]] &&
  grep -q 'brief of c-002: read your inbox' "$D/handoff/$rid-g-002.seed.md" &&
  pass "18. g-002 -> c-002: back to claude, g-002 (no brief of its own) seeded from c-002's brief" || fail "18. back rc=$rc $(cat "$T/o"); $(cat "$D/lease.conf")"
grep -qx 'done --agent g-002' "$T/lane-done.log" 2>/dev/null && ! grep -q 'c-00' "$T/lane-done.log" && pass "18. the stand-in g-002's lane row is set done, no c-00x row (SPL-9721)" || fail "18. lane rows: $(cat "$T/lane-done.log" 2>&1)"
w18 c; echo 'pick=grok reason=grok is the main' >"$T/mix.out"; echo no >"$T/ack.mode.g-002"
act DRY_RUN=0 "${V18[@]}" ROTATE_ROLE_VENDOR=grok >"$T/o" 2>&1
grep -qx 'LEASE_MASTER=c-002' "$D/lease.conf" && [[ "$(holder)" == c-002 && ! -e "$D/rotate.hold" && -d "$S/c-002" && ! -L "$S/c-002" && -d "$T/proc/102" ]] &&
  grep -q 'lease.conf LEASE_MASTER back to c-002; seat switch back g-002 -> c-002' "$T/o" &&
  pass "18. a grok M with no ack: lease.conf, hold and dirs back to c-002, the old M keeps the lease" || fail "18. no-ack: $(grep -E 'FAIL|SWITCH' "$T/o"; cat "$D/lease.conf"; ls -l "$S")"
! grep -q ERRTRAP "$T/o" "$T/ack.out" && pass "18. no stray failing command under the ERR trap" || fail "18. ERRTRAP: $(grep ERRTRAP "$T/o" "$T/ack.out")"
rm -rf "$S"/[acgmq]-00[23] "$D/briefs/brief-dispatcher-"[acgmq]-00*

# --- 19. T-STANDBY-SWAP (SPL-1777): a standby box replaces a seat whose vendor is out ----------
# sb: grok seats g-002 / g-003, the dispatch lease on sat, g-002 on grok's limit
# a stub claude cli: claude can act here on any host, the CI runner included
# (it has no ~/.local/bin/claude; SPL-8390's standby vendor reads that as out)
printf '#!/bin/sh\n' >"$T/bin/claude-cli"; chmod +x "$T/bin/claude-cli"
sb() {
  w18 g; rm -rf "$D/wd" "$T/mix.out"
  echo 'LEASE_FLEET=main' >>"$D/lease.conf"; echo "g-002@sat $(date +%s)" >"$D/lease"; cp "$D/lease" "$T/lease.before"
  mkdir -p "$D/wd/ctx.1/g-002" "$D/wd/ctx.1/g-003"
  echo 'HIT S2 kind=limit pane: You hit your weekly limit' >"$D/wd/ctx.1/g-002/out.s2"; : >"$D/wd/ctx.1/g-003/out.s2"
}
sb; act "${V18[@]}" ROTATE_ROLE_VENDOR= ROTATE_CLAUDE_BIN="$T/bin/claude-cli" >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 ]] && grep -q -- '-master STANDBY PLAN g-002 (grok, pid 102) is out (S2 kind=limit [0-9]*s ago: pane: You hit your weekly limit): the master seat goes to c-002 (claude: dispatch seats: claude); the dispatch lease stays g-002@sat' "$T/o" &&
  ! grep -q 'failover STANDBY' "$T/o" && [[ ! -e "$T/spawn.log" && ! -e "$S/c-002" ]] && grep -qx 'LEASE_MASTER=g-002' "$D/lease.conf" &&
  pass "19. dry run: plans g-002 -> c-002, leaves g-003, moves nothing" || fail "19. dry rc=$rc: $(cat "$T/o")"
sb; act DRY_RUN=0 "${V18[@]}" ROTATE_ROLE_VENDOR= ROTATE_CLAUDE_BIN="$T/bin/claude-cli" >"$T/o" 2>&1; rc=$?
rid="$(awk '$3 == "STANDBY" && $4 == "OK" {print $2}' "$D/rotate.log" | sed -n 1p)"
[[ $rc -eq 0 && "$rid" == *-master ]] && grep -q "^spawn claude c-002 " "$T/spawn.log" && ! grep -q ' g-003 ' "$T/spawn.log" &&
  [[ "$(cat "$T/proc/2002/comm" 2>/dev/null)" == claude && ! -d "$T/proc/102" && -d "$T/proc/103" ]] &&
  grep -qx 'LEASE_MASTER=c-002' "$D/lease.conf" && grep -qx 'LEASE_FAILOVER=g-003' "$D/lease.conf" && [[ ! -e "$S/g-002" ]] &&
  grep -q " $rid DONE OK standby master seat: c-002 (claude, pid 2002) replaces g-002; the dispatch lease stays g-002@sat" "$T/o" &&
  pass "19. lease remote + g-002 on its limit: replaced by c-002 (claude, the guard's vendor), g-003 untouched ($rid)" ||
  fail "19. swap rc=$rc: $(cat "$T/o") $(cat "$T/ack.out" 2>/dev/null); conf: $(cat "$D/lease.conf")"
cmp -s "$D/lease" "$T/lease.before" && [[ ! -e "$D/rotate.hold" ]] && ! grep -q 'dispatch-lease' "$T/send.log" &&
  ! grep -qE " $rid (HOLD|RELEASE OK|REFRESH)" "$D/rotate.log" &&
  pass "19. the lease file unchanged, no hold, no release, no refresh, no lease note" || fail "19. lease: $(cat "$D/lease") / $(cat "$T/lease.before"); $(grep -E 'dispatch-lease' "$T/send.log"; grep -E 'HOLD|RELEASE|REFRESH' "$D/rotate.log")"
grep -q "send c-900 -> c-900 result dispatch-rotate-$rid .*STANDBY SWAP $rid on box-desk: g-002 (grok) was out .*c-002 (claude) now holds the standby master seat. The dispatch lease stays g-002@sat. Seat its desks: do_spl_desk_up" "$T/send.log" &&
  pass "19. the orchestrator gets one STANDBY SWAP result naming do_spl_desk_up" || fail "19. note: $(cat "$T/send.log")"
! grep -q ERRTRAP "$T/o" "$T/ack.out" && pass "19. no stray failing command under the ERR trap" || fail "19. ERRTRAP: $(grep ERRTRAP "$T/o" "$T/ack.out")"
sb; act DRY_RUN=0 "${V18[@]}" ROTATE_CMD=heal ROTATE_HEAL_CONFIRM=0 ROTATE_ROLE_VENDOR= ROTATE_CLAUDE_BIN="$T/bin/claude-cli" >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 ]] && grep -q "^spawn claude c-002 " "$T/spawn.log" && grep -qx 'LEASE_MASTER=c-002' "$D/lease.conf" && cmp -s "$D/lease" "$T/lease.before" &&
  ! grep -q 'HEAL SKIP standby' "$T/o" &&
  pass "19. the heal cron (ROTATE_CMD=heal) replaces it the same way" || fail "19. heal rc=$rc: $(cat "$T/o")"
# SPL-1820: ROTATE_ROLE_VENDOR=grok with lane-mix still picking grok: the
# guard reads g-002's limit verdict itself (spl_rotate_grok_out) -> claude
sb; echo 'pick=grok reason=grok is the main' >"$T/mix.out"
act DRY_RUN=0 "${V18[@]}" ROTATE_ROLE_VENDOR=grok >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 ]] && grep -q "^spawn claude c-002 " "$T/spawn.log" && grep -qx 'LEASE_MASTER=c-002' "$D/lease.conf" &&
  grep -q 'ROTATE_ROLE_VENDOR=grok, but grok is on its limit (g-002 S2 kind=limit' "$T/o" &&
  pass "19. ROTATE_ROLE_VENDOR=grok, lane-mix picks grok, g-002 on its limit: the guard gives claude, c-002 replaces it" || fail "19. grok guard rc=$rc: $(cat "$T/o")"
# control: a guard that picks the dead vendor again (blind to the verdict: ROTATE_GROK_LIMIT_FRESH=-1)
sb; echo 'pick=grok reason=grok is the main' >"$T/mix.out"
act DRY_RUN=0 "${V18[@]}" ROTATE_ROLE_VENDOR=grok ROTATE_GROK_LIMIT_FRESH=-1 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && ! -e "$T/spawn.log" && -d "$T/proc/102" ]] && grep -qx 'LEASE_MASTER=g-002' "$D/lease.conf" && cmp -s "$D/lease" "$T/lease.before" &&
  grep -q -- '-master STANDBY SKIP g-002 (grok) is out (S2 kind=limit .*), but its successor would be grok too (ROTATE_ROLE_VENDOR=grok: grok): no replacement' "$D/rotate.log" &&
  pass "19. control: the guard picks grok again -> no replacement, the reason in rotate.log" || fail "19. same vendor rc=$rc: $(cat "$T/o")"
# control: a verdict older than the seat's process (pid 102 is 2 h old)
sb; TZ=UTC touch -d '3 hours ago' "$D/wd/ctx.1/g-002/out.s2"
act DRY_RUN=0 "${V18[@]}" ROTATE_ROLE_VENDOR= ROTATE_DISPATCH_MIN_AGE=99999 >"$T/o" 2>&1
grep -q ' GATE SKIP standby (dispatch lease: g-002@sat)' "$T/o" && [[ ! -e "$T/spawn.log" ]] && grep -qx 'LEASE_MASTER=g-002' "$D/lease.conf" &&
  pass "19. control: a verdict older than the seat's process -> GATE SKIP standby" || fail "19. stale: $(cat "$T/o")"
# control: healthy seats on the standby box
sb; : >"$D/wd/ctx.1/g-002/out.s2"
act DRY_RUN=0 "${V18[@]}" ROTATE_ROLE_VENDOR= ROTATE_DISPATCH_MIN_AGE=99999 >"$T/o" 2>&1
grep -q ' GATE SKIP standby (dispatch lease: g-002@sat)' "$T/o" && [[ ! -e "$T/spawn.log" ]] && ! grep -q STANDBY "$T/o" &&
  pass "19. control: healthy standby seats under ROTATE_DISPATCH_MIN_AGE -> GATE SKIP standby (FR-044)" || fail "19. healthy: $(cat "$T/o")"
# SPL-1869 (owner t1 e799211c, answer A): claude seats under
# ROTATE_ROLE_VENDOR=claude, c-002 on its limit, grok able: the grok standby
# replaces it; control: ROTATE_GROK_STANDBY=0 = claude again, no replacement
sbc() {
  w18 c; rm -rf "$D/wd" "$T/mix.out"
  echo 'LEASE_FLEET=main' >>"$D/lease.conf"; echo "c-002@sat $(date +%s)" >"$D/lease"
  mkdir -p "$D/wd/ctx.1/c-002" "$D/wd/ctx.1/c-003"
  echo "HIT S2 kind=limit pane: You've hit your session limit · resets 8:20pm" >"$D/wd/ctx.1/c-002/out.s2"; : >"$D/wd/ctx.1/c-003/out.s2"
  echo 'pick=grok reason=grok is the main' >"$T/mix.out"
}
sbc; act "${V18[@]}" ROTATE_ROLE_VENDOR=claude ROTATE_CLAUDE_BIN="$T/bin/claude-cli" >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 ]] && grep -q -- "-master STANDBY PLAN c-002 (claude, pid 102) is out (S2 kind=limit [0-9]*s ago: pane: You've hit your session limit · resets 8:20pm): the master seat goes to g-002 (grok: ROTATE_ROLE_VENDOR=claude, claude cannot act (c-002 S2 kind=limit 0m ago: pane: You've hit your session limit · resets 8:20pm): the grok standby); the dispatch lease stays c-002@sat" "$T/o" &&
  ! grep -q 'failover STANDBY' "$T/o" && [[ ! -e "$T/spawn.log" ]] && grep -qx 'LEASE_MASTER=c-002' "$D/lease.conf" &&
  pass "19. SPL-1869 claude seat c-002 on its limit, ROTATE_ROLE_VENDOR=claude: the grok standby g-002 is planned" || fail "19. standby rc=$rc: $(cat "$T/o")"
sbc; act "${V18[@]}" ROTATE_ROLE_VENDOR=claude ROTATE_CLAUDE_BIN="$T/bin/claude-cli" ROTATE_GROK_STANDBY=0 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && ! -e "$T/spawn.log" ]] && grep -qx 'LEASE_MASTER=c-002' "$D/lease.conf" &&
  grep -q -- '-master STANDBY SKIP c-002 (claude) is out (S2 kind=limit .*), but its successor would be claude too (ROTATE_ROLE_VENDOR=claude, ROTATE_GROK_STANDBY=0: claude): no replacement' "$T/o" &&
  pass "19. SPL-1869 control: ROTATE_GROK_STANDBY=0 -> claude again, no replacement" || fail "19. standby off rc=$rc: $(cat "$T/o")"
# SPL-4507 (box 1 2026-10-24 23:16Z): the swap decides grok, and a second
# lane-mix call during the run would say grok cannot act. The run spawns
# the vendor the swap decided, and asks lane-mix once.
sbc; rm -f "$T/mix.asked"; printf 'grok      100%%        0%%     0%%     0 no   skip (grok limit); share to claude\npick=claude reason=claude under\n' >"$T/mix.then"
act DRY_RUN=0 "${V18[@]}" ROTATE_ROLE_VENDOR=claude ROTATE_CLAUDE_BIN="$T/bin/claude-cli" >"$T/o" 2>&1; rc=$?
rid="$(awk '$3 == "STANDBY" && $4 == "OK" {print $2}' "$D/rotate.log" | sed -n 1p)"
[[ $rc -eq 0 ]] && grep -q "^spawn grok g-002 " "$T/spawn.log" && ! grep -q "^spawn claude " "$T/spawn.log" &&
  grep -q " $rid STANDBY OK c-002 .*: grok replaces it, no hold" "$T/o" && grep -qx 'LEASE_MASTER=g-002' "$D/lease.conf" &&
  [[ "$(grep -c 'LANE_MIX_SPLIT_KIND=claude=0 grok=100' "$T/mix.log")" == 1 ]] &&
  pass "19. SPL-4507 the swap's vendor (grok) is the one spawned; lane-mix asked once" ||
  fail "19. SPL-4507 rc=$rc mix calls $(grep -c . "$T/mix.log" 2>/dev/null): $(cat "$T/spawn.log" 2>/dev/null) $(cat "$T/o")"
rm -f "$T/mix.then" "$T/mix.asked"
# SPL-4728 (box 1 2026-10-24 16:05Z, R7 c-750 N1): the swap decides grok,
# and grok's limit verdict is filed after the decision (its lane-mix call),
# at the QUIESCE before the spawn. The run stops before the seat switch,
# the old seat keeps the role, nothing spawns; control: a clean grok
# verdict filed then = grok is spawned.
sb4728() {
  sbc; rm -f "$T/spawn.log" "$T/hook-fail.log"
  printf 'mkdir -p "$SPOOL_ROOT/dispatch/wd/ctx.1/g-009"; printf "%%s\\n" "%s" >"$SPOOL_ROOT/dispatch/wd/ctx.1/g-009/out.s2"; touch -d "@$(( $(date +%%s) + 1 ))" "$SPOOL_ROOT/dispatch/wd/ctx.1/g-009/out.s2"\n' "$1" >"$T/tmux/hook"
  act DRY_RUN=0 "${V18[@]}" ROTATE_ROLE_VENDOR=claude ROTATE_CLAUDE_BIN="$T/bin/claude-cli" >"$T/o" 2>&1; rc=$?
}
sb4728 "HIT S2 kind=limit pane: You hit your weekly limit"
[[ -e "$T/tmux/hook.ran" && ! -e "$T/spawn.log" ]] && grep -qx 'LEASE_MASTER=c-002' "$D/lease.conf" && [[ ! -e "$S/g-002" ]] &&
  grep -q -- "-master FAIL FAIL SPAWN: the decided vendor grok went on its limit after the decision (g-009 S2 kind=limit 0m ago: pane: You hit your weekly limit): no spawn; the old session (pid 102) keeps the role" "$D/rotate.log" &&
  [[ "$(grep -c 'LANE_MIX_SPLIT_KIND=claude=0 grok=100' "$T/mix.log")" == 1 && ! -e "$T/hook-fail.log" ]] && ! grep -q ERRTRAP "$T/o" &&
  pass "19. SPL-4728 grok's limit filed after the swap decided grok: FAIL SPAWN, no seat switch, no spawn, c-002 keeps the seat" ||
  fail "19. SPL-4728 stale rc=$rc: $(cat "$T/spawn.log" 2>/dev/null) $(grep -E 'FAIL|SPAWN' "$D/rotate.log" 2>/dev/null) $(cat "$T/o")"
sb4728 "S2 ok"
[[ -e "$T/tmux/hook.ran" && ! -e "$T/hook-fail.log" ]] && grep -q "^spawn grok g-002 " "$T/spawn.log" && grep -qx 'LEASE_MASTER=g-002' "$D/lease.conf" && ! grep -q 'went on its limit' "$D/rotate.log" &&
  pass "19. SPL-4728 control: a clean grok verdict filed after the decision -> grok g-002 is spawned" ||
  fail "19. SPL-4728 control rc=$rc: $(cat "$T/spawn.log" 2>/dev/null) $(grep -E 'FAIL|SPAWN' "$D/rotate.log" 2>/dev/null)"
rm -f "$T/tmux/hook" "$T/tmux/hook.armed" "$T/tmux/hook.ran"
# SPL-8378: a-003@sat handback blocked when claude seats show S2 kind=login (even with idle c-346 clean)
sba03() {
  world; rm -rf "$S/c-90"* "$S"/[acgmq]-00[23] "$D/briefs/brief-dispatcher-"[acgmq]-00* "$D/wd" "$D/role-failover"
  printf 'LEASE_MASTER=c-002\nLEASE_FAILOVER=a-003\nLEASE_ORCH=c-900\nLEASE_ENV=prd\nLEASE_TENANT=t1\nASKS_OWNER=HUM-10\nLEASE_FLEET=main\n' >"$D/lease.conf"
  mkdir -p "$S/c-002/inbox" "$S/c-002/outbox" "$S/c-002/archive" "$S/a-003/inbox" "$S/a-003/outbox" "$S/a-003/archive" "$D/role-failover"
  for n in 002 003; do echo "brief of c-$n: read your inbox" >"$D/briefs/brief-dispatcher-c-$n.md"; done
  echo "c-003 a-003 agy 20261218T0200Z-failover-dispatch 1700000000" >"$D/role-failover/seat.003"
  rm -rf "$T/proc/"[0-9]*; "$T/bin/proc" 102 c-002 7200 claude; "$T/bin/proc" 103 a-003 7200 agy
  printf '%%2\t102\t$0\tc-002@box > dispatcher\n%%3\t103\t$0\ta-003@box > dispatcher\n' >"$T/tmux/panes"
  echo "c-002@sat $(date +%s)" >"$D/lease"
}
V8378=(ROTATE_ROLE_ID_FOLLOWS_VENDOR=1 ROTATE_SWITCH_DESK_ENVS= ROTATE_ROLE_VENDOR=claude ROTATE_CLAUDE_BIN="$T/bin/claude-cli")
sba03; now8378=$(date +%s)
mkdir -p "$D/wd/ctx.1/c-217" "$D/wd/ctx.1/c-346"
echo "HIT S2 kind=login pane: Login expired · Please run /login" >"$D/wd/ctx.1/c-217/out.s2"
touch -d "@$(( now8378 - 20 ))" "$D/wd/ctx.1/c-217/out.s2"
: >"$D/wd/ctx.1/c-346/out.s2"
printf '{"state":"idle","progress_ts":"%s"}\n' "$(date -u -d "@$(( now8378 - 3600 ))" +%FT%TZ)" >"$D/wd/ctx.1/c-346/heartbeat"
touch -d "@$(( now8378 - 5 ))" "$D/wd/ctx.1/c-346/out.s2"
act DRY_RUN=0 "${V8378[@]}" ROTATE_CMD=heal ROTATE_HEAL_CONFIRM=0 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && ! -e "$T/spawn.log" ]] && grep -qx 'LEASE_FAILOVER=a-003' "$D/lease.conf" &&
  grep -q 'HEAL SKIP standby (dispatch lease: c-002@sat)' "$T/o" &&
  pass "19. SPL-8378: S2 kind=login on c-217 + idle clean c-346: heal skips, no a-003 -> c-003 handback" ||
  fail "19. SPL-8378 heal login+idle rc=$rc: $(cat "$T/o") $(cat "$T/spawn.log" 2>/dev/null)"
# active S2 kind=limit + newer clean c-346 (5s later) also keeps a-003 (fails on origin/master too)
echo "HIT S2 kind=limit pane: You have hit your limit" >"$D/wd/ctx.1/c-217/out.s2"
touch -d "@$(( now8378 - 20 ))" "$D/wd/ctx.1/c-217/out.s2"
act DRY_RUN=0 "${V8378[@]}" ROTATE_CMD=heal ROTATE_HEAL_CONFIRM=0 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && ! -e "$T/spawn.log" ]] && grep -qx 'LEASE_FAILOVER=a-003' "$D/lease.conf" &&
  pass "19. SPL-8378: active S2 kind=limit on c-217 + newer clean c-346: no handback" ||
  fail "19. SPL-8378 heal limit+clean rc=$rc: $(cat "$T/o")"
# spl_rotate_limit_since counts S2 kind=login for claude
mkdir -p "$D/wd/ctx.1/c-009"
echo "HIT S2 kind=login pane: Login expired" >"$D/wd/ctx.1/c-009/out.s2"
touch -d "@$(( now8378 + 5 ))" "$D/wd/ctx.1/c-009/out.s2"
out_ls="$(SPOOL_ROOT="$S" LANE_MIX_WD_DIR="$D/wd" bash -c 'source "$1"; spl_rotate_limit_since claude "$2"' _ "$PROJ_ROOT/src/bash/run/spl-rotate-lib.func.sh" "$now8378")"
[[ "$out_ls" == "c-009 S2 kind=login "* ]] &&
  pass "19. SPL-8378: spl_rotate_limit_since catches S2 kind=login for claude" ||
  fail "19. SPL-8378 limit_since: '$out_ls'"
rm -rf "$D/wd/ctx.1/c-009"
# control: c-217 itself clears -> a-003 -> c-003 handback runs
: >"$D/wd/ctx.1/c-217/out.s2"
act DRY_RUN=0 "${V8378[@]}" ROTATE_CMD=heal ROTATE_HEAL_CONFIRM=0 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 ]] && grep -q '^spawn claude c-003 ' "$T/spawn.log" && grep -qx 'LEASE_FAILOVER=c-003' "$D/lease.conf" &&
  pass "19. SPL-8378 control: c-217 itself clears -> a-003 -> c-003 handback completes" ||
  fail "19. SPL-8378 control rc=$rc: $(cat "$T/o") $(cat "$T/spawn.log" 2>/dev/null)"
rm -rf "$S"/[acgmq]-00[23] "$D/briefs/brief-dispatcher-"[acgmq]-00* "$D/wd" "$D/role-failover"
# SPL-8390 (a standby box 2026-12-18: c-002 / c-003 on "Login expired" ~5 h, watchdog
# asks 7ab00684, 7e69c1b6, never swapped): no ROTATE_ROLE_VENDOR (the box
# default), c-002 on S2 kind=login; its episode (<wd>/c-002.ep.S2.lc) began
# ARG s ago; grok able (lane-mix picks it)
sbl() {
  sbc
  echo "HIT S2 kind=login pane: Login expired · Please run /login" >"$D/wd/ctx.1/c-002/out.s2"
  [[ -z "$1" ]] || echo "$(( $(date +%s) - $1 ))" >"$D/wd/c-002.ep.S2.lc"
}
V8390=("${V18[@]}" ROTATE_ROLE_VENDOR= ROTATE_CLAUDE_BIN="$T/bin/claude-cli")
sbl 3600; act "${V8390[@]}" >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && ! -e "$T/spawn.log" ]] && grep -qx 'LEASE_MASTER=c-002' "$D/lease.conf" && ! grep -q 'failover STANDBY' "$T/o" &&
  grep -q -- "-master STANDBY PLAN c-002 (claude, pid 102) is out (S2 kind=login [0-9]*s ago, on the login screen 36[0-9][0-9]s (>= 900s), login-check did not restore it: pane: Login expired · Please run /login): the master seat goes to g-002 (grok: dispatch seats: claude; but claude cannot act (c-002 S2 kind=login 0m ago: pane: Login expired · Please run /login): the grok standby)" "$T/o" &&
  pass "19. SPL-8390 c-002 on S2 kind=login for 1 h, no ROTATE_ROLE_VENDOR: the grok standby g-002 is planned, nothing moved" ||
  fail "19. SPL-8390 plan rc=$rc: $(cat "$T/o")"
sbl 3600; act DRY_RUN=0 "${V8390[@]}" ROTATE_CMD=heal ROTATE_HEAL_CONFIRM=0 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 ]] && grep -q "^spawn grok g-002 " "$T/spawn.log" && ! grep -q "^spawn claude " "$T/spawn.log" &&
  grep -qx 'LEASE_MASTER=g-002' "$D/lease.conf" && grep -qx 'LEASE_FAILOVER=c-003' "$D/lease.conf" &&
  grep -q -- "-master DONE OK standby master seat: g-002 (grok, pid [0-9]*) replaces c-002" "$T/o" && ! grep -q ERRTRAP "$T/o" &&
  pass "19. SPL-8390 the heal cron swaps c-002 (login) for grok g-002, c-003 untouched" ||
  fail "19. SPL-8390 heal rc=$rc: $(cat "$T/o") $(cat "$T/spawn.log" 2>/dev/null)"
sbl 60; echo "$(( $(date +%s) - 30 ))" >"$D/wd/c-002.ep.S2.dm"
act "${V8390[@]}" >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 ]] && grep -q -- "-master STANDBY PLAN c-002 (claude, pid 102) is out (S2 kind=login [0-9]*s ago, the watchdog asked a human to /login [0-9]*s ago: .*the master seat goes to g-002 (grok:" "$T/o" &&
  pass "19. SPL-8390 a young episode the watchdog already asked a human for (.ep.S2.dm): out at once, grok planned" ||
  fail "19. SPL-8390 dm rc=$rc: $(cat "$T/o")"
# controls: login-check may still restore it (episode 60 s old, or no episode
# file): no swap; seats under ROTATE_DISPATCH_MIN_AGE, so GATE SKIP standby
for ep in 60 ""; do
  sbl "$ep"; act DRY_RUN=0 "${V8390[@]}" ROTATE_DISPATCH_MIN_AGE=99999 >"$T/o" 2>&1; rc=$?
  [[ $rc -eq 0 && ! -e "$T/spawn.log" ]] && grep -qx 'LEASE_MASTER=c-002' "$D/lease.conf" && ! grep -q STANDBY "$T/o" &&
    grep -q ' GATE SKIP standby (dispatch lease: c-002@sat)' "$T/o" &&
    pass "19. SPL-8390 control: a login episode ${ep:-with no file} (< 900 s, no human asked): not out, no swap" ||
    fail "19. SPL-8390 young '${ep}' rc=$rc: $(cat "$T/o")"
done
# control: grok cannot act either -> no replacement, both reasons named
sbl 3600; printf 'grok      100%%        0%%     0%%     0 no   skip (no grok cli); share to claude\npick=claude reason=claude under\n' >"$T/mix.out"
act DRY_RUN=0 "${V8390[@]}" >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && ! -e "$T/spawn.log" ]] && grep -qx 'LEASE_MASTER=c-002' "$D/lease.conf" &&
  grep -q -- "-master STANDBY SKIP c-002 (claude) is out (S2 kind=login .*), but its successor would be claude too (dispatch seats: claude; claude cannot act (c-002 S2 kind=login .*), but the grok standby cannot either (no grok cli)): no replacement" "$T/o" &&
  pass "19. SPL-8390 control: grok cannot act either -> no replacement, both reasons in the log" ||
  fail "19. SPL-8390 no grok rc=$rc: $(cat "$T/o")"
rm -rf "$S"/[acgmq]-00[23] "$D/briefs/brief-dispatcher-"[acgmq]-00* "$D/wd"

# --- 20. SPL-1837 (1): a run started INSIDE a dispatcher pane re-runs itself detached ------------
cat >"$T/bin/setsid" <<'EOF'
#!/usr/bin/env bash
echo "setsid $* DRY_RUN=${DRY_RUN:-} ROTATE_FORCE=${ROTATE_FORCE:-}" >>"$T/setsid.log"
flock -n 9 9>>"$SPOOL_ROOT/dispatch/rotate.dispatch.lock" && echo "rotate lock free" >>"$T/setsid.log"
flock -n 8 8>>"$SPOOL_ROOT/c-902/lifetime/restart.lock" && echo "id lock free" >>"$T/setsid.log"
exit 0
EOF
chmod +x "$T/bin/setsid"
inside() {  # PPID: pid 3001, a bash whose parent is PPID
  world; rm -f "$T/setsid.log"; mkdir -p "$T/proc/3001"; echo bash >"$T/proc/3001/comm"
  echo "3001 (bash) S $1 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 $(( (UP - 5) * TCK ))" >"$T/proc/3001/stat"
}
for in_pid in 102 103; do
  inside "$in_pid"
  act DRY_RUN=0 ROTATE_FORCE=1 ROTATE_SELF_PID=3001 ROTATE_SETSID="$T/bin/setsid" >"$T/o" 2>&1; rc=$?
  pn="%${in_pid#10}"
  [[ $rc -eq 0 && ! -e "$T/spawn.log" && ! -e "$D/rotate.hold" && ! -e "$D/rotate.dispatch.ctx" ]] &&
    grep -q " GATE SKIP inside: this run is in $pn, which QUIESCE would interrupt; re-run detached (setsid), log $D/rotate.dispatch.detached.log" "$T/o" &&
    grep -q "^setsid env ROTATE_DETACHED=1 $T/bin/run -a do_spl_dispatch_rotate DRY_RUN=0 ROTATE_FORCE=1\$" "$T/setsid.log" &&
    grep -qx 'rotate lock free' "$T/setsid.log" && grep -qx 'id lock free' "$T/setsid.log" && ! grep -q 'Escape' "$T/tmux/log" 2>/dev/null &&
    pass "20. SPL-1837: run inside $pn: re-run detached, both locks free, no hold, no Escape" || fail "20. inside $pn rc=$rc $(cat "$T/o") $(cat "$T/setsid.log" 2>&1) | $(cat "$T/tmux/log" 2>&1) | $(ls "$T" "$D")"
done
inside 102
act DRY_RUN=0 ROTATE_FORCE=1 ROTATE_SELF_PID=3001 ROTATE_SETSID="$T/bin/setsid" ROTATE_DETACHED=1 >"$T/o" 2>&1; rc=$?
[[ $rc -ne 0 && ! -e "$T/setsid.log" && ! -e "$D/rotate.hold" ]] && grep -q " GATE SKIP inside: this detached run is still in %2" "$T/o" &&
  pass "20. a detached run still inside the pane: refused, no second re-run" || fail "20. loop rc=$rc $(cat "$T/o")"
# CONTROL: a run outside every pane rotates as before
inside 1
act DRY_RUN=0 ROTATE_FORCE=1 ROTATE_SELF_PID=3001 ROTATE_SETSID="$T/bin/setsid" >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && ! -e "$T/setsid.log" && "$(ctx ROTATE_PHASE)" == DONE ]] &&
  pass "20. CONTROL: a run outside the panes rotates to DONE, no re-run" || fail "20. control rc=$rc $(cat "$T/o")"

# --- 21. SPL-1890: a failover that cannot take the lease = GATE SKIP, no HOLD, no owner page ------
# 20261014T0215Z-master on sat: c-003 on its weekly limit (wd S2 HIT every 30 s),
# HOLD waited 240 s for a lease move that never came, then FAIL + ask + DM.
world; rm -f "$D"/rotate.dispatch.told.*; echo "HIT S2 $(date +%s)" >"$D/wd.c-903"
act DRY_RUN=0 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && ! -e "$T/spawn.log" && ! -e "$D/rotate.hold" && "$(holder)" == c-902 && -d "$T/proc/102" ]] &&
  grep -q ' GATE SKIP failover not able: c-903 wd S2: HIT [0-9]*s ago' "$T/o" && ! grep -q ' FAIL ' "$T/o" &&
  pass "21. SPL-1890: failover on a fresh watchdog HIT: GATE SKIP, no hold, no spawn, the lease stays on c-902" ||
  fail "21. unable failover rc=$rc $(cat "$T/o")"
! grep -q '^do_spl_ask_put\|^do_spl_desk_reply\|^do_spl_fleet_notice' "$T/run.log" 2>/dev/null &&
  [[ "$(grep -c 'send c-900 -> c-900 note dispatch-rotate .*ROTATION SKIP failover not able: c-903' "$T/send.log" 2>/dev/null)" == 1 ]] &&
  pass "21. ... no ask, no owner DM; the orchestrator gets one note" || fail "21. alert legs: $(cat "$T/run.log" "$T/send.log" 2>&1)"
act DRY_RUN=0 >"$T/o" 2>&1
grep -q ' GATE SKIP failover not able' "$T/o" && [[ "$(grep -c 'ROTATION SKIP failover not able' "$T/send.log")" == 1 ]] &&
  pass "21. ... the next hour skips again without a second note" || fail "21. second run: $(cat "$T/o") $(cat "$T/send.log")"
world; echo "HIT S2 $(date +%s)" >"$D/wd.c-903"
act >"$T/o" 2>&1
grep -q ' GATE SKIP failover not able: c-903' "$T/o" && ! grep -q ' HOLD PLAN ' "$T/o" &&
  pass "21. ... a dry run shows the same SKIP, no HOLD PLAN" || fail "21. dry: $(cat "$T/o")"
# CONTROLS: a watchdog HIT older than WD_FRESH, or an OK verdict, rotates as before
for v in "HIT S2 $(( $(date +%s) - 600 ))" "OK $(date +%s)"; do
  world; rm -f "$D"/rotate.dispatch.told.*; echo "$v" >"$D/wd.c-903"
  act DRY_RUN=0 >"$T/o" 2>&1; rc=$?
  [[ $rc -eq 0 && "$(ctx ROTATE_PHASE)" == DONE ]] && ! grep -q 'failover not able' "$T/o" &&
    pass "21. CONTROL: wd.c-903 '${v%% [0-9]*}' (old or OK) rotates to DONE" || fail "21. control '$v' rc=$rc $(cat "$T/o")"
done
rm -f "$D/wd.c-903"

# --- 22. SPL-2555: grok's limit is judged by the newest verdict across seats ---------------------
# go: the real lib, sourced in a subshell, on its own watchdog dir
go() { ( export SPOOL_ROOT="$S" LANE_MIX_WD_DIR="$T/wd22"; source "$PROJ_ROOT/src/bash/run/spl-rotate-lib.func.sh"; spl_rotate_grok_out ); }
v22() {  # ID AGE VERDICT: one out.s2 written AGE ago
  mkdir -p "$T/wd22/ctx.1/$1"; printf '%s\n' "$3" >"$T/wd22/ctx.1/$1/out.s2"; TZ=UTC touch -d "$2" "$T/wd22/ctx.1/$1/out.s2"
}
rm -rf "$T/wd22"; v22 g-178 '3 days ago' 'HIT S2 kind=limit pane: You hit your weekly limit'; v22 g-002 '1 hour ago' ''
o="$(go)"; [[ -z "$o" ]] && pass "22. g-178 limit 3 days ago, g-002 clean 1 h ago: grok is not out" || fail "22. stale seat: '$o'"
rm -rf "$T/wd22"; v22 g-178 '1 hour ago' 'HIT S2 kind=limit pane: You hit your weekly limit'; v22 g-002 '3 hours ago' ''
o="$(go)"; [[ "$o" == 'g-178 S2 kind=limit 60m ago: pane: You hit your weekly limit' ]] &&
  pass "22. control: the newest verdict across seats is a limit: out ($o)" || fail "22. newest limit: '$o'"
rm -rf "$T/wd22"; v22 g-178 '2 days ago' 'HIT S2 kind=limit pane: weekly'
o="$(go)"; [[ "$o" == 'g-178 S2 kind=limit '*'m ago: pane: weekly' ]] && pass "22. control: one seat alone on its limit: out" || fail "22. alone: '$o'"
rm -rf "$T/wd22"; v22 g-002 '10 minutes ago' 'HIT S2 kind=limit pane: weekly'; v22 g-003 '10 minutes ago' ''
touch -r "$T/wd22/ctx.1/g-002/out.s2" "$T/wd22/ctx.1/g-003/out.s2"
o="$(go)"; [[ "$o" == 'g-002 S2 kind=limit 10m ago: pane: weekly' ]] && pass "22. control: a tie with a limit: out" || fail "22. tie: '$o'"
rm -rf "$T/wd22"; v22 g-178 '8 days ago' 'HIT S2 kind=limit pane: weekly'
o="$(go)"; [[ -z "$o" ]] && pass "22. control: a limit older than ROTATE_GROK_LIMIT_FRESH: not out" || fail "22. old: '$o'"

# --- 23. SPL-2899 (B): the lease moves to ANOTHER box during HOLD = HOLD SKIP standby, no alert ---
# rotation-failures-2026-10-22.md row 2a: box 2's HOLD waited for c-003@<box-2>
# while box 1 took the lease back as c-002@<box-1>: FAIL HOLD + ask, the role
# served the whole time. Fleet mode (the loop moves the lease, not the hold).
fleet_world() { world; rm -f "$D"/fleet.*; echo 'LEASE_FLEET=main' >>"$D/lease.conf"; echo "c-902@box-desk $(date +%s)" >"$D/lease"; }
fleet_world
( while [[ ! -e "$D/rotate.hold" ]]; do command sleep 0.05; done; echo "c-902@box-main $(date +%s)" >"$D/lease" ) & mover=$!
act DRY_RUN=0 ROTATE_TEST_REAL=1 >"$T/o" 2>&1; rc=$?
kill "$mover" 2>/dev/null; wait "$mover" 2>/dev/null
[[ $rc -eq 0 && ! -e "$D/rotate.hold" && ! -e "$T/spawn.log" && -d "$T/proc/102" ]] &&
  grep -q ' HOLD SKIP standby (lease c-902@box-main)' "$T/o" && ! grep -q ' FAIL ' "$T/o" &&
  pass "23. (B) the lease on another box during HOLD: HOLD SKIP standby, no hold left, nothing spawned" || fail "23. (B) rc=$rc $(cat "$T/o")"
! grep -q '^do_spl_ask_put\|^do_spl_fleet_notice' "$T/run.log" 2>/dev/null &&
  pass "23. (B) ... no ask, no ops notice" || fail "23. (B) alerted: $(cat "$T/run.log" 2>&1)"
act DRY_RUN=0 ROTATE_DISPATCH_MIN_AGE=99999 >"$T/o" 2>&1
! grep -qE ' (RESUME|FAIL) ' "$T/o" && grep -q ' GATE SKIP standby (dispatch lease: c-902@box-main)' "$T/o" &&
  pass "23. (B) ... the next run gates afresh (no RESUME of the skipped hold)" || fail "23. (B) next run: $(cat "$T/o")"
# CONTROL: the lease never moves (stays on this box) = FAIL HOLD + ask, as before
fleet_world
act DRY_RUN=0 >"$T/o" 2>&1; rc=$?
[[ $rc -ne 0 ]] && grep -q ' FAIL FAIL HOLD: the lease did not move to c-903' "$T/o" && ! grep -q 'HOLD SKIP' "$T/o" &&
  grep -q '^do_spl_ask_put .*ASK_SUMMARY=ROTATION FAILED master PROMOTE' "$T/run.log" &&
  pass "23. (B) CONTROL: the lease stays on this box: FAIL HOLD + ask" || fail "23. (B) control rc=$rc $(cat "$T/o") $(cat "$T/run.log" 2>&1)"

# --- 24. SPL-2899 (C): a fresh fleet.dispatch.hub-down = GATE SKIP hub-down, no hold -------------
# row 2b: HUB-UNREACHABLE at 17:14Z, GATE OK at 17:15Z, then FAIL HOLD + ask:
# with the hub down no lease can move. The marker is SPL-2865's, only read here.
fleet_world; echo "$(( $(date +%s) - 30 ))" >"$D/fleet.dispatch.hub-down"
act DRY_RUN=0 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && ! -e "$D/rotate.hold" && ! -e "$T/spawn.log" && "$(holder)" == c-902@box-desk ]] &&
  grep -q ' GATE SKIP hub-down (the hub was unreachable from here [0-9]*s ago' "$T/o" && ! grep -qE ' (GATE OK|FAIL) ' "$T/o" &&
  ! grep -q '^do_spl_ask_put' "$T/run.log" 2>/dev/null &&
  pass "24. (C) a fresh hub-down marker: GATE SKIP hub-down, no hold, no ask" || fail "24. (C) rc=$rc $(cat "$T/o") $(cat "$T/run.log" 2>&1)"
act >"$T/o" 2>&1
grep -q ' GATE SKIP hub-down' "$T/o" && ! grep -q ' HOLD PLAN ' "$T/o" &&
  pass "24. (C) ... a dry run shows the same SKIP" || fail "24. (C) dry: $(cat "$T/o")"
# CONTROL: a marker older than LEASE_STALE (180 s) gates as before (local mode: to DONE)
world; echo "$(( $(date +%s) - 600 ))" >"$D/fleet.dispatch.hub-down"
act DRY_RUN=0 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && "$(ctx ROTATE_PHASE)" == DONE ]] && ! grep -q 'hub-down' "$T/o" &&
  pass "24. (C) CONTROL: a hub-down marker 600s old: rotates to DONE" || fail "24. (C) control rc=$rc $(cat "$T/o")"
rm -f "$D"/fleet.*

# --- 25. SPL-2899 (F): RELEASE with the lease kept on a better-vendor failover = RELEASE SKIP ----
# row 6: master g-002 (grok), failover c-003 (claude); the fleet's vendor rank
# keeps the lease on c-003 past RELEASE's wait: RELEASE FAIL + ask, while the
# lease came back by FALLBACK-WAIT 3 min later. The live shape at RELEASE.
at_rank() {  # <master> <failover wd verdict or ->
  world; rm -rf "$S/g-902" "$T/ai.g-902" "$D"/wd.*; mkdir -p "$S/g-902/inbox" "$S/g-902/outbox"
  sed -i "s/^LEASE_MASTER=.*/LEASE_MASTER=$1/" "$D/lease.conf"; echo 'LEASE_FLEET=main' >>"$D/lease.conf"
  echo "c-903@box-desk $(date +%s)" >"$D/lease"
  rm -rf "$T/proc/102"; "$T/bin/proc" 2902 "$1" 0; printf '%%2902\t2902\t$0\t%s@box\n' "$1" >>"$T/tmux/panes"; echo 2902 >"$T/ai.$1"
  [[ "$2" == - ]] || echo "$2" >"$D/wd.c-903"
  date +%s >"$D/rotate.dispatch.last"
  printf 'ROTATE_RID=20261019T1915Z-master\nROTATE_PHASE=RELEASE\nROTATE_OLD_PID=102\nROTATE_OLD_PANE=%%2\nROTATE_NEW_PID=2902\nROTATE_NEW_PANE=%%2902\n' >"$D/rotate.dispatch.ctx"
}
at_rank g-902 -
act DRY_RUN=0 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && "$(ctx ROTATE_PHASE)" == DONE ]] && grep -q ' RELEASE SKIP vendor rank: the lease stays on c-903@box-desk (claude) over g-902 (grok)' "$T/o" &&
  ! grep -qE ' (RELEASE FAIL|FAIL FAIL) ' "$T/o" && ! grep -q '^do_spl_ask_put' "$T/run.log" 2>/dev/null &&
  pass "25. (F) grok master, the lease kept on the claude failover: RELEASE SKIP vendor rank, DONE, no ask" || fail "25. (F) rc=$rc phase=$(ctx ROTATE_PHASE) $(cat "$T/o") $(cat "$T/run.log" 2>&1)"
! grep -q 'NOT healthy' "$T/send.log" 2>/dev/null && ! grep -q REFRESH "$T/o" &&
  pass "25. (F) ... no NOT-healthy note, no refresh of the acting failover" || fail "25. (F) note: $(cat "$T/o") $(cat "$T/send.log" 2>&1)"
# CONTROL: the claude failover cannot act (fresh watchdog HIT) = RELEASE FAIL + ask, as before
at_rank g-902 "HIT S2 $(date +%s)"
act DRY_RUN=0 >"$T/o" 2>&1; rc=$?
[[ $rc -ne 0 ]] && grep -q ' RELEASE FAIL the lease is still c-903@box-desk' "$T/o" && ! grep -q 'RELEASE SKIP' "$T/o" &&
  grep -q '^do_spl_ask_put .*ASK_SUMMARY=ROTATION FAILED master RELEASE' "$T/run.log" &&
  pass "25. (F) CONTROL: the failover not able: RELEASE FAIL + ask" || fail "25. (F) control-able rc=$rc $(cat "$T/o")"
rm -f "$D/wd.c-903"
# CONTROL: same vendor (claude master, claude failover) = RELEASE FAIL, as before
at_rank c-902 -
act DRY_RUN=0 >"$T/o" 2>&1; rc=$?
[[ $rc -ne 0 ]] && grep -q ' RELEASE FAIL the lease is still c-903@box-desk' "$T/o" && ! grep -q 'RELEASE SKIP' "$T/o" &&
  pass "25. (F) CONTROL: no better vendor on the failover: RELEASE FAIL" || fail "25. (F) control-rank rc=$rc $(cat "$T/o")"
! grep -q ERRTRAP "$T/o" && pass "25. no stray failing command under the ERR trap" || fail "25. ERRTRAP: $(grep ERRTRAP "$T/o")"
rm -rf "$S/g-902"

# --- 26. SPL-3395: ROTATE_ROLE_VENDOR=agy seats agy as the dispatcher --------------------------
# owner HUM-10 (t1 2144cff4, msg 1515a472; poll aed5a733 answer C): train agy
# for the dispatcher role, "live with a net"; the orch stays claude|grok (orch 15)
AGY='pick=agy launcher=/agy-spawn kind=specs_and_docs reason=agy is the main'
world; echo "$AGY" >"$T/mix.out"
act ROTATE_ROLE_VENDOR=agy ROTATE_LEASE_KINDS="claude agy" >"$T/o" 2>&1
grep -q " SPAWN PLAN rename %2 .*; $T/bin/spawn agy c-902 .*; vendor: ROTATE_ROLE_VENDOR=agy: agy" "$T/o" &&
  grep -q " REFRESH PLAN .*c-903 (pid 103, .*) the same way, no hold; $T/bin/spawn agy" "$T/o" &&
  grep -qx 'LANE_MIX_KIND=specs_and_docs LANE_MIX_SPLIT_KIND=claude=0 grok=0 agy=100 qwen=0 mistral=0 backup=claude' "$T/mix.log" &&
  pass "26. ROTATE_ROLE_VENDOR=agy: the SPAWN plan names agy for the master and the failover" || fail "26. plan: $(grep -E 'SPAWN PLAN|REFRESH PLAN' "$T/o"; cat "$T/mix.log" 2>&1)"
world; printf 'agy       100%%        0%%     0%%     0 no   skip (agy limit (a-104 S2 kind=limit 5m ago)); share to claude\npick=claude launcher=/claude-spawn kind=specs_and_docs reason=claude under\n' >"$T/mix.out"
act ROTATE_ROLE_VENDOR=agy ROTATE_LEASE_KINDS="claude agy" >"$T/o" 2>&1
grep -q " SPAWN PLAN .*; $T/bin/spawn claude c-902 .*vendor: ROTATE_ROLE_VENDOR=agy, but agy limit (a-104 S2 kind=limit 5m ago): claude" "$T/o" &&
  pass "26. ROTATE_ROLE_VENDOR=agy with agy on its limit: claude, the reason named" || fail "26. limit: $(grep 'SPAWN PLAN' "$T/o")"
world; printf 'agy       100%%        0%%     0%%     0 no   skip (no agy cli); share to claude\npick=claude launcher=/claude-spawn kind=specs_and_docs reason=claude under\n' >"$T/mix.out"
act ROTATE_ROLE_VENDOR=agy ROTATE_LEASE_KINDS="claude agy" >"$T/o" 2>&1
grep -q " SPAWN PLAN .*; $T/bin/spawn claude c-902 .*vendor: ROTATE_ROLE_VENDOR=agy, but no agy cli: claude" "$T/o" &&
  pass "26. ROTATE_ROLE_VENDOR=agy with no agy CLI: claude, the reason named" || fail "26. no cli: $(grep 'SPAWN PLAN' "$T/o")"
world; echo "$AGY" >"$T/mix.out"
act ROTATE_ROLE_VENDOR=agy ROTATE_LEASE_KINDS="claude" >"$T/o" 2>&1
grep -q " SPAWN PLAN .*; $T/bin/spawn claude c-902 .*ROTATE_ROLE_VENDOR=agy, but the fleet lease does not count an agy process as the holder: claude" "$T/o" &&
  pass "26. ROTATE_ROLE_VENDOR=agy, a lease that counts only claude: claude" || fail "26. lease guard: $(grep 'SPAWN PLAN' "$T/o")"
world; echo "$AGY" >"$T/mix.out"
act ROTATE_ROLE_VENDOR=agy >"$T/o" 2>&1
grep -q " SPAWN PLAN .*; $T/bin/spawn agy c-902 .*vendor: ROTATE_ROLE_VENDOR=agy: agy" "$T/o" &&
  pass "26. the real lease probe counts an agy process as the holder" || fail "26. real probe: $(grep 'SPAWN PLAN' "$T/o")"
world; echo "$AGY" >"$T/mix.out"
act DRY_RUN=0 ROTATE_ROLE_VENDOR=agy ROTATE_LEASE_KINDS="claude agy" >"$T/o" 2>&1; rc=$?
rid="$(awk '$3 == "GATE" && $4 == "OK" {print $2}' "$D/rotate.log" | sed -n 1p)"; frid="${rid%-master}-failover"
[[ $rc -eq 0 && "$(cat "$T/proc/2902/comm" 2>/dev/null)" == agy && "$(cat "$T/proc/2903/comm" 2>/dev/null)" == agy && ! -d "$T/proc/102" && ! -d "$T/proc/103" ]] &&
  grep -q "^spawn agy c-902 " "$T/spawn.log" && grep -q "^spawn agy c-903 " "$T/spawn.log" && grep -q " $rid DONE OK fresh c-902" "$T/o" &&
  grep -q "send c-902 -> c-902 result dispatch-rotate-$rid .*ACK rotation $rid: c-902 pid 2902" "$T/send.log" &&
  grep -q "send c-903 -> c-903 result dispatch-rotate-$frid .*ACK rotation $frid: c-903 pid 2903" "$T/send.log" && [[ "$(holder)" == c-902 ]] &&
  pass "26. ROTATE_ROLE_VENDOR=agy: agy M and F ack from their first prompt, M holds the lease ($rid)" || fail "26. happy rc=$rc $(cat "$T/o") $(cat "$T/ack.out" 2>/dev/null)"
world; echo "$AGY" >"$T/mix.out"
act ROTATE_ROLE_VENDOR= >"$T/o" 2>&1
grep -q " SPAWN PLAN rename %2 .*; $T/bin/spawn claude c-902 " "$T/o" && [[ ! -e "$T/mix.log" ]] &&
  pass "26. no ROTATE_ROLE_VENDOR: claude stays the dispatcher, lane-mix not asked" || fail "26. default: $(grep 'SPAWN PLAN' "$T/o")"
! grep -q ERRTRAP "$T/o" && pass "26. no stray failing command under the ERR trap" || fail "26. ERRTRAP: $(grep ERRTRAP "$T/o")"

# --- 27. SPL-4795: the 30-min rule refreshes the seats of a standby box ---------------------------
sbr() {
  world; echo 'LEASE_FLEET=main' >>"$D/lease.conf"; echo "c-902@sat $(date +%s)" >"$D/lease"
  cp "$D/lease" "$T/lease.before"; cp "$D/lease.conf" "$T/conf.before"
  mkdir -p "$S/c-903/handoff.d"; echo 'next: finish the t1 relay' >"$S/c-903/handoff.d/next.md"
}
sbr; act >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && ! -e "$T/spawn.log" && ! -e "$D/rotate.log" && -d "$T/proc/102" && -d "$T/proc/103" ]] &&
  grep -q -- '-master STANDBY PLAN refresh c-902 (claude, pid 102, 7200s old >= 1200s, pane %2): a fresh claude session as c-902; the dispatch lease stays c-902@sat' "$T/o" &&
  grep -q -- '-failover STANDBY PLAN refresh c-903 (claude, pid 103, 7200s old >= 1200s, pane %3)' "$T/o" &&
  pass "27. dry run: both standby seats planned, nothing spawned or logged" || fail "27. dry rc=$rc: $(cat "$T/o")"
sbr; printf 'working on the t1 relay\n✻ Cogitating (12s · esc to interrupt)\n' >"$T/tmux/screen.%3"
act DRY_RUN=0 >"$T/o" 2>&1; rc=$?
mrid="$(awk '$3 == "STANDBY" && $4 == "OK" && $2 ~ /-master$/ {print $2}' "$D/rotate.log" | sed -n 1p)"; frid="${mrid%-master}-failover"
[[ $rc -eq 0 && -n "$mrid" ]] && grep -q "^spawn claude c-902 " "$T/spawn.log" && grep -q "^spawn claude c-903 " "$T/spawn.log" &&
  [[ -d "$T/proc/2902" && -d "$T/proc/2903" && ! -d "$T/proc/102" && ! -d "$T/proc/103" ]] &&
  grep -q " $mrid DONE OK standby master seat refreshed: c-902 pid 102 -> 2902; the dispatch lease stays c-902@sat" "$D/rotate.log" &&
  grep -q " $frid DONE OK standby failover seat refreshed: c-903 pid 103 -> 2903; the dispatch lease stays c-902@sat" "$D/rotate.log" &&
  [[ "$(ctx ROTATE_PHASE)" == DONE ]] &&
  pass "27. lease on sat, seats 2 h old: c-902 and c-903 get fresh sessions under their own ids ($mrid)" ||
  fail "27. refresh rc=$rc: $(cat "$T/o") $(cat "$T/ack.out" 2>/dev/null)"
grep -q " $frid QUIESCE WAIT busy-rotated" "$D/rotate.log" &&
  pass "27. a busy seat is rotated after the grace, and that is logged (QUIESCE WAIT busy-rotated)" || fail "27. busy: $(grep QUIESCE "$D/rotate.log")"
cmp -s "$D/lease" "$T/lease.before" && cmp -s "$D/lease.conf" "$T/conf.before" && [[ ! -e "$D/rotate.hold" ]] &&
  ! grep -q 'dispatch-lease' "$T/send.log" && ! grep -qE " (HOLD|RELEASE OK|REFRESH|SWITCH) " "$D/rotate.log" &&
  [[ "$(cat "$S/c-903/handoff.d/next.md")" == 'next: finish the t1 relay' ]] &&
  pass "27. the lease and lease.conf unchanged, no hold, no lease note, no seat switch, handoff.d/next.md kept" ||
  fail "27. lease: $(cat "$D/lease") conf: $(diff "$T/conf.before" "$D/lease.conf"); $(grep -E 'HOLD|RELEASE|REFRESH|SWITCH' "$D/rotate.log")"
act DRY_RUN=0 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 ]] && grep -q ' GATE SKIP standby (dispatch lease: c-902@sat): no seat due (c-902 [0-9]*s c-903 [0-9]*s; < 1200s)' "$T/o" &&
  [[ "$(grep -c '^spawn ' "$T/spawn.log")" == 2 ]] &&
  pass "27. control: the next run with fresh seats -> GATE SKIP standby, no seat due" || fail "27. young rc=$rc: $(cat "$T/o")"
! grep -q ERRTRAP "$T/o" "$T/ack.out" && pass "27. no stray failing command under the ERR trap" || fail "27. ERRTRAP: $(grep ERRTRAP "$T/o" "$T/ack.out")"

# --- 28. SPL-4795: ROTATE_CMD=age reports a dispatcher past 30 min + grace, once ------------------
nage() { local n; n="$(grep -c 'DISPATCHER AGE' "$T/send.log" 2>/dev/null)"; echo "${n:-0}"; }
world; act ROTATE_CMD=age >"$T/o" 2>&1; rc=$?
[[ $rc -eq 3 && "$(nage)" == 0 ]] && grep -qx 'SEAT c-902@box-desk master pid 102 7200s OLD' "$T/o" && grep -qx 'SEAT c-903@box-desk failover pid 103 7200s OLD' "$T/o" &&
  pass "28. dry run: one SEAT line per seat, OLD past 2700s, rc 3, no note" || fail "28. dry rc=$rc: $(cat "$T/o")"
act ROTATE_CMD=age DRY_RUN=0 >"$T/o" 2>&1; rc=$?
act ROTATE_CMD=age DRY_RUN=0 >/dev/null 2>&1
[[ $rc -eq 3 && "$(nage)" == 1 ]] && grep -q 'send c-900 -> c-900 note dispatch-rotate .*DISPATCHER AGE on box-desk: older than 2700s (30 min + grace, SPL-4795): c-902 pid 102 120 min c-903 pid 103 120 min' "$T/send.log" &&
  pass "28. two runs past the limit: ONE note to the orchestrator naming both seats" || fail "28. note rc=$rc n=$(nage): $(cat "$T/send.log" 2>/dev/null)"
rm -rf "$T/proc/102" "$T/proc/103"; "$T/bin/proc" 102 c-902 600; "$T/bin/proc" 103 c-903 1700
act ROTATE_CMD=age DRY_RUN=0 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && "$(nage)" == 1 ]] && grep -qx 'SEAT c-902@box-desk master pid 102 600s OK' "$T/o" && grep -qx 'SEAT c-903@box-desk failover pid 103 1700s OK' "$T/o" &&
  ! ls "$D"/rotate.dispatch.age.told.* >/dev/null 2>&1 &&
  pass "28. seats under the limit: OK, rc 0, the mark cleared" || fail "28. young rc=$rc: $(cat "$T/o")"
rm -rf "$T/proc/103"; act ROTATE_CMD=age DRY_RUN=0 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 ]] && grep -qx 'SEAT c-903@box-desk failover pid - -s DOWN' "$T/o" &&
  pass "28. a seat with no process: DOWN (the heal's to start)" || fail "28. down rc=$rc: $(cat "$T/o")"
world; printf 'ROTATE_RID=20261104T1145Z-master\nROTATE_PHASE=ACK\n' >"$D/rotate.dispatch.ctx"
act ROTATE_CMD=age DRY_RUN=0 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 3 && "$(nage)" == 0 ]] && grep -q '^AGE WAIT rotation 20261104T1145Z-master in flight at ACK: no note' "$T/o" &&
  pass "28. control: a rotation in flight -> AGE WAIT, no note" || fail "28. in flight rc=$rc n=$(nage): $(cat "$T/o")"
act ROTATE_CMD=age ROTATE_DISPATCH_MAX_AGE=x >"$T/o" 2>&1; rc=$?
[[ $rc -ne 0 ]] && grep -q 'FATAL ROTATE_DISPATCH_MAX_AGE must be a whole number' "$T/o" &&
  pass "28. ROTATE_DISPATCH_MAX_AGE=x refused" || fail "28. knob rc=$rc: $(cat "$T/o")"
! grep -q ERRTRAP "$T/o" && pass "28. no stray failing command under the ERR trap" || fail "28. ERRTRAP: $(grep ERRTRAP "$T/o")"

# --- 29. SPL-4795: a standby refresh asks the guard, it does not keep a vendor the guard drops ------
# box 1 2026-11-04 13:46:27Z: g-002 refreshed as grok (the id's letter) while the
# guard (no ROTATE_ROLE_VENDOR: dispatch seats: claude) said claude: FAIL SPAWN on grok's weekly limit
sbg() {
  w18 g; rm -rf "$D/wd" "$T/mix.out"
  echo 'LEASE_FLEET=main' >>"$D/lease.conf"; echo "c-002@sat $(date +%s)" >"$D/lease"; cp "$D/lease" "$T/lease.before"
  mkdir -p "$D/wd/ctx.1/g-002" "$D/wd/ctx.1/g-003"; : >"$D/wd/ctx.1/g-002/out.s2"; : >"$D/wd/ctx.1/g-003/out.s2"
}
sbg; act DRY_RUN=0 "${V18[@]}" ROTATE_ROLE_VENDOR= ROTATE_CLAUDE_BIN="$T/bin/claude-cli" >"$T/o" 2>&1; rc=$?
mrid="$(awk '$3 == "STANDBY" && $4 == "OK" && $2 ~ /-master$/ {print $2}' "$D/rotate.log" | sed -n 1p)"
[[ $rc -eq 0 && -n "$mrid" ]] && grep -q "^spawn claude c-002 " "$T/spawn.log" && grep -q "^spawn claude c-003 " "$T/spawn.log" &&
  ! grep -q '^spawn grok ' "$T/spawn.log" && grep -qx 'LEASE_MASTER=c-002' "$D/lease.conf" && grep -qx 'LEASE_FAILOVER=c-003' "$D/lease.conf" &&
  grep -q " $mrid STANDBY OK g-002 (grok, pid 102, pane %2) is out (due at 7200s, and the guard gives claude, not grok (dispatch seats: claude))" "$D/rotate.log" &&
  grep -q " $mrid DONE OK standby master seat: c-002 (claude, pid 2002) replaces g-002; the dispatch lease stays c-002@sat" "$D/rotate.log" &&
  pass "29. standby grok seats due, guard says claude: refreshed as c-002 / c-003 (claude), not respawned as grok ($mrid)" ||
  fail "29. handback rc=$rc: $(cat "$T/o") $(cat "$T/spawn.log" 2>/dev/null); conf: $(cat "$D/lease.conf")"
cmp -s "$D/lease" "$T/lease.before" && [[ ! -e "$D/rotate.hold" ]] && ! grep -qE " $mrid (HOLD|RELEASE OK|REFRESH)" "$D/rotate.log" &&
  pass "29. the lease file unchanged, no hold, no release, no refresh" || fail "29. lease: $(cat "$D/lease") / $(cat "$T/lease.before")"
# control: the guard names the seat's own vendor (grok, lane-mix picks it, no limit on file) -> refreshed in place as g-002
sbg; echo 'pick=grok reason=grok is the main' >"$T/mix.out"
act DRY_RUN=0 "${V18[@]}" ROTATE_ROLE_VENDOR=grok >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 ]] && grep -q "^spawn grok g-002 " "$T/spawn.log" && ! grep -q '^spawn claude ' "$T/spawn.log" && grep -qx 'LEASE_MASTER=g-002' "$D/lease.conf" &&
  grep -q -- "-master DONE OK standby master seat refreshed: g-002 pid 102 -> " "$D/rotate.log" &&
  pass "29. control: the guard gives grok -> g-002 refreshed in place under its own id" || fail "29. same-vendor rc=$rc: $(cat "$T/o")"
! grep -q ERRTRAP "$T/o" "$T/ack.out" && pass "29. no stray failing command under the ERR trap" || fail "29. ERRTRAP: $(grep ERRTRAP "$T/o" "$T/ack.out")"
# the swapped-in grok seat's 30-min refresh: the guard gives claude, claude
# still on its login -> refreshed as grok g-002, no handback onto the login
sbg; mkdir -p "$D/wd/ctx.1/c-217"; echo "HIT S2 kind=login pane: Login expired · Please run /login" >"$D/wd/ctx.1/c-217/out.s2"
echo 'pick=grok reason=grok is the main' >"$T/mix.out"
act DRY_RUN=0 "${V8390[@]}" >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 ]] && grep -q "^spawn grok g-002 " "$T/spawn.log" && ! grep -q '^spawn claude ' "$T/spawn.log" && grep -qx 'LEASE_MASTER=g-002' "$D/lease.conf" &&
  grep -q -- "-master DONE OK standby master seat refreshed: g-002 pid 102 -> " "$D/rotate.log" &&
  pass "29. SPL-8390 a grok standby seat due while claude is on its login: refreshed as grok, no handback onto the login" ||
  fail "29. SPL-8390 refresh rc=$rc: $(cat "$T/o") $(cat "$T/spawn.log" 2>/dev/null)"
# R7 W1: the login verdict is 7 h old (past the 6 h limit window), no clean
# claude verdict since: a login does not heal by waiting -> still grok g-002
sbg; mkdir -p "$D/wd/ctx.1/c-217"; echo "HIT S2 kind=login pane: Login expired · Please run /login" >"$D/wd/ctx.1/c-217/out.s2"
touch -d "@$(( $(date +%s) - 25200 ))" "$D/wd/ctx.1/c-217/out.s2"
echo 'pick=grok reason=grok is the main' >"$T/mix.out"
act DRY_RUN=0 "${V8390[@]}" >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 ]] && grep -q "^spawn grok g-002 " "$T/spawn.log" && ! grep -q '^spawn claude ' "$T/spawn.log" && grep -qx 'LEASE_MASTER=g-002' "$D/lease.conf" &&
  grep -q -- "-master DONE OK standby master seat refreshed: g-002 pid 102 -> " "$D/rotate.log" &&
  pass "29. SPL-8390 R7 W1 the login verdict 7 h old, no clean claude verdict: g-002 refreshed as grok, not handed back onto the login" ||
  fail "29. SPL-8390 R7 W1 7 h login rc=$rc: $(cat "$T/o") $(cat "$T/spawn.log" 2>/dev/null)"
# control: a limit verdict 7 h old heals (the 6 h window holds for limits) -> handed back to claude c-002
sbg; mkdir -p "$D/wd/ctx.1/c-217"; echo "HIT S2 kind=limit pane: You've hit your limit" >"$D/wd/ctx.1/c-217/out.s2"
touch -d "@$(( $(date +%s) - 25200 ))" "$D/wd/ctx.1/c-217/out.s2"
echo 'pick=grok reason=grok is the main' >"$T/mix.out"
act DRY_RUN=0 "${V8390[@]}" >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 ]] && grep -q "^spawn claude c-002 " "$T/spawn.log" && ! grep -q '^spawn grok g-002 ' "$T/spawn.log" && grep -qx 'LEASE_MASTER=c-002' "$D/lease.conf" &&
  pass "29. SPL-8390 R7 W1 control: a limit verdict 7 h old has healed -> g-002 handed back to claude c-002" ||
  fail "29. SPL-8390 R7 W1 control 7 h limit rc=$rc: $(cat "$T/o") $(cat "$T/spawn.log" 2>/dev/null)"
rm -rf "$S"/[acgmq]-00[23] "$D/briefs/brief-dispatcher-"[acgmq]-00*

# --- 30. SPL-5333: the lease comes back after ROTATE_PROMOTE_WAIT = RELEASE OK, not FAIL ---------
# 20261111T1545Z-master and 1645Z-master on sat: RELEASE FAIL 240 s after the
# release, the lease back on c-002@sat 291 s and 484 s after it. In fleet mode
# the fleet loop moves it back: the master able on its next tick, then
# LEASE_SEAT_HOLD (2) ticks in a row; under load a tick is 100-180 s apart
# (n=55 master releases on sat 2026-11-10..11: median 158 s, 9 over 240 s,
# max 484 s). RELEASE waits ROTATE_RELEASE_WAIT (600 s) for it. The live
# shape at RELEASE (case 12's at_release); the hub row moves back on the 6th
# 1 s poll, past ROTATE_PROMOTE_WAIT=3.
release_back_at() {  # <polls>
  rm -f "$T/rel.n"
  cat >"$T/at-sleep.1" <<HOOK
n=\$(( \$(cat "\$T/rel.n" 2>/dev/null || echo 0) + 1 )); echo "\$n" >"\$T/rel.n"
if (( n >= $1 )); then echo "c-902@box-desk \$(date +%s)" >"\$T/spool/dispatch/lease"; else cp "\$T/at-sleep.ran" "\$T/at-sleep.1"; fi
HOOK
}
at_release c-903@box-desk; release_back_at 6
act DRY_RUN=0 ROTATE_RELEASE_WAIT=20 >"$T/o" 2>&1; rc=$?
rm -f "$T/at-sleep.1"
[[ $rc -eq 0 && "$(ctx ROTATE_PHASE)" == DONE ]] && grep -q ' RELEASE OK the lease is c-902@box-desk' "$T/o" &&
  ! grep -qE ' (RELEASE FAIL|FAIL FAIL) ' "$T/o" && ! grep -q '^do_spl_ask_put' "$T/run.log" 2>/dev/null && [[ ! -e "$T/hook-fail.log" ]] &&
  pass "30. the lease back after ROTATE_PROMOTE_WAIT, within ROTATE_RELEASE_WAIT: RELEASE OK, DONE, no ask" ||
  fail "30. slow hand-back rc=$rc phase=$(ctx ROTATE_PHASE) polls=$(cat "$T/rel.n" 2>/dev/null) $(cat "$T/o") $(cat "$T/run.log" "$T/hook-fail.log" 2>/dev/null)"
# CONTROL: a lease that never comes back still FAILs after ROTATE_RELEASE_WAIT, with the ask
at_release c-903@box-desk
act DRY_RUN=0 ROTATE_RELEASE_WAIT=8 >"$T/o" 2>&1; rc=$?
[[ $rc -ne 0 ]] && grep -q ' RELEASE FAIL the lease is still c-903@box-desk 8s after the release' "$T/o" &&
  grep -q '^do_spl_ask_put .*ASK_SUMMARY=ROTATION FAILED master RELEASE' "$T/run.log" &&
  pass "30. CONTROL: a lease that never comes back: RELEASE FAIL after ROTATE_RELEASE_WAIT + ask" || fail "30. control rc=$rc $(cat "$T/o")"
# CONTROL: the lease on another machine still ends RELEASE SKIP standby (FR-044)
at_release c-903@box-main
act DRY_RUN=0 ROTATE_RELEASE_WAIT=8 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && "$(ctx ROTATE_PHASE)" == DONE ]] && grep -q ' RELEASE SKIP standby (lease c-903@box-main)' "$T/o" &&
  ! grep -q '^do_spl_ask_put' "$T/run.log" 2>/dev/null &&
  pass "30. CONTROL: the lease on another machine: RELEASE SKIP standby, no ask" || fail "30. control-remote rc=$rc $(cat "$T/o")"
! grep -q ERRTRAP "$T/o" && pass "30. no stray failing command under the ERR trap" || fail "30. ERRTRAP: $(grep ERRTRAP "$T/o")"


# --- 31. SPL-5684: a standby box refreshes no seat while the hub is down --------------------------
# spec 175 section 5.3: the standby refresh ran before the hub-down gate, so a
# box that could not reach the hub restarted its seats and alerted. A fresh
# fleet.dispatch.hub-down = GATE SKIP hub-down, no STANDBY OK refresh, no spawn.
sbr; echo "$(( $(date +%s) - 30 ))" >"$D/fleet.dispatch.hub-down"
act DRY_RUN=0 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 && ! -e "$T/spawn.log" && -d "$T/proc/102" && -d "$T/proc/103" ]] &&
  grep -q ' GATE SKIP hub-down (the hub was unreachable from here [0-9]*s ago' "$T/o" &&
  ! grep -q 'STANDBY OK refresh' "$T/o" "$D/rotate.log" && ! grep -q '^do_spl_ask_put' "$T/run.log" 2>/dev/null &&
  pass "31. standby box, a fresh hub-down marker: GATE SKIP hub-down, no STANDBY OK refresh, no spawn, no ask" ||
  fail "31. hub-down standby rc=$rc $(cat "$T/o")"
# CONTROL: a hub-down marker 600 s old: the seats are refreshed as in case 27
sbr; echo "$(( $(date +%s) - 600 ))" >"$D/fleet.dispatch.hub-down"
act DRY_RUN=0 >"$T/o" 2>&1; rc=$?
[[ $rc -eq 0 ]] && grep -q 'STANDBY OK refresh c-902' "$D/rotate.log" && ! grep -q 'hub-down' "$T/o" &&
  pass "31. CONTROL: a hub-down marker 600s old: the standby seats are refreshed" || fail "31. control rc=$rc $(cat "$T/o")"
! grep -q ERRTRAP "$T/o" && pass "31. no stray failing command under the ERR trap" || fail "31. ERRTRAP: $(grep ERRTRAP "$T/o")"


# --- 32. SPL-6616: HOLD waits for a fleet pass, not a fixed clock --------------------------------
# rotation-failures-2026-10-22.md row 2c: sat 2026-11-26 08:45Z, load ~56 on
# 16 CPUs: HOLD waited its fixed ROTATE_PROMOTE_WAIT (240 s), FAIL HOLD +
# ask "c-002 keeps acting" at 08:49:34, and the fleet loop's CAS landed 11 s
# later anyway (hold to CAS on sat since 11-19, n=376: p50 52 s, max 253 s).
# Fixed: past ROTATE_PROMOTE_WAIT HOLD waits for a full fleet pass that
# started after the hold (fleet.dispatch.age's 3rd field, the pass's start,
# newer than the hold, then a newer one), capped at 2 x ROTATE_PROMOTE_WAIT.
# hold_fleet_at <stamp poll> <cas poll|0> <2nd stamp poll|0> [<stamp offset>]:
# a stub fleet loop on HOLD's 1 s polls (counted only while rotate.hold is
# there): it stamps a pass that started <offset> (default 1) s after the
# hold, lands the CAS (c-903@box-desk), stamps a later pass; once the hold is
# gone after a CAS it hands the lease back to c-902 (RELEASE).
hold_fleet_at() {
  rm -f "$T/hold.n"
  cat >"$T/at-sleep.1" <<HOOK
d="\$T/spool/dispatch"
if [[ ! -e "\$d/rotate.hold" ]]; then
  if [[ -e "\$T/hold.n" && "$2" != 0 ]] && (( \$(cat "\$T/hold.n") >= $2 )); then echo "c-902@box-desk \$(date +%s)" >"\$d/lease"; fi
  cp "\$T/at-sleep.ran" "\$T/at-sleep.1"; exit 0
fi
n=\$(( \$(cat "\$T/hold.n" 2>/dev/null || echo 0) + 1 )); echo "\$n" >"\$T/hold.n"
at=\$(cut -d' ' -f2 "\$d/rotate.hold")
if (( n == $1 )); then echo "c-902@box-desk 30 \$(( at + ${4:-1} ))" >"\$d/fleet.dispatch.age"; fi
if (( n == $3 )); then echo "c-902@box-desk 30 \$(( at + ${4:-1} + 1 ))" >"\$d/fleet.dispatch.age"; fi
if (( n == $2 )); then echo "c-903@box-desk \$(date +%s)" >"\$d/lease"; fi
cp "\$T/at-sleep.ran" "\$T/at-sleep.1"
HOOK
}
# the pass stamped at poll 2, the CAS on poll 6, past ROTATE_PROMOTE_WAIT=5
# (origin/master before the fix: FAIL FAIL HOLD + a PROMOTE ask at poll 5).
# The 2 x 5 = 10 s cap leaves 4 s of margin over the CAS poll: on a loaded
# runner each 1 s poll overruns (SPL-6691), and an 8 s cap left only 2 s.
fleet_world; hold_fleet_at 2 6 0
act DRY_RUN=0 ROTATE_PROMOTE_WAIT=5 ROTATE_RELEASE_WAIT=20 >"$T/o" 2>&1; rc=$?
rm -f "$T/at-sleep.1"
grep -q ' HOLD OK rotate.hold = c-902; the lease is c-903@box-desk' "$T/o" && ! grep -q 'FAIL FAIL HOLD' "$T/o" &&
  grep -q ' HOLD WAIT fleet pass slow ([0-9]*s)' "$T/o" && ! grep -q 'PROMOTE' "$T/run.log" 2>/dev/null && [[ ! -e "$T/hook-fail.log" ]] &&
  pass "32. the CAS after ROTATE_PROMOTE_WAIT, a pass newer than the hold still running: HOLD WAIT fleet pass slow, HOLD OK, no PROMOTE ask" ||
  fail "32. slow pass rc=$rc polls=$(cat "$T/hold.n" 2>/dev/null) $(cat "$T/o") $(cat "$T/run.log" "$T/hook-fail.log" 2>/dev/null)"
# CONTROL: that pass ends (a newer stamp, poll 5) with the lease still on c-902
# = FAIL HOLD + ask at once, before the 2 x 4 s cap
fleet_world; hold_fleet_at 2 0 5
act DRY_RUN=0 ROTATE_PROMOTE_WAIT=4 >"$T/o" 2>&1; rc=$?
rm -f "$T/at-sleep.1"
[[ $rc -ne 0 && "$(cat "$T/hold.n")" -lt 8 && ! -e "$D/rotate.hold" ]] && grep -q ' FAIL FAIL HOLD: the lease did not move to c-903 in [0-9]*s (it is c-902@box-desk); c-902 keeps acting' "$T/o" &&
  grep -q '^do_spl_ask_put .*ASK_SUMMARY=ROTATION FAILED master PROMOTE' "$T/run.log" &&
  pass "32. CONTROL: a full pass after the hold leaves the lease on the master: FAIL HOLD + ask before the cap" ||
  fail "32. control pass-over rc=$rc polls=$(cat "$T/hold.n" 2>/dev/null) $(cat "$T/o") $(cat "$T/run.log" 2>&1)"
# CONTROL: passes stamped BEFORE the hold do not count: the wait runs to the
# 2 x ROTATE_PROMOTE_WAIT cap, then FAIL HOLD + ask. "Ran to the cap" is read
# from the FAIL line's "in <n>s" (ROTATE_HOLD_WAITED, HOLD's own $SECONDS),
# never from the poll count: on a loaded runner each 1 s poll overruns, so
# the 8 s cap ends after 7 polls (SPL-6691: CI run 46028960915, polls=7, "in 8s").
fleet_world; hold_fleet_at 1 0 3 -9
act DRY_RUN=0 ROTATE_PROMOTE_WAIT=4 >"$T/o" 2>&1; rc=$?
rm -f "$T/at-sleep.1"
waited=$(sed -n 's/.* FAIL FAIL HOLD: the lease did not move to c-903 in \([0-9][0-9]*\)s .*/\1/p' "$T/o"); waited="${waited%%$'\n'*}"
[[ $rc -ne 0 && "${waited:-0}" -ge 8 ]] &&
  grep -q '^do_spl_ask_put .*ASK_SUMMARY=ROTATION FAILED master PROMOTE' "$T/run.log" &&
  pass "32. CONTROL: pass stamps older than the hold: the wait runs to the 2x cap, FAIL HOLD + ask" ||
  fail "32. control stale stamps rc=$rc waited=${waited:-none}s (cap 8s) polls=$(cat "$T/hold.n" 2>/dev/null) $(cat "$T/o") $(cat "$T/run.log" 2>&1)"
# item 2: the CAS lands the moment the hold is removed (a pass in flight, as
# at 08:49:45): the lease is read again, the FAIL line and the alert do not
# say "c-902 keeps acting". The fixture rm (BASH_ENV) moves the lease to F
# when rotate.hold goes.
fleet_world
cat >"$T/rm-cas.sh" <<'EOF'
rm() { local a rc=0; command rm "$@" || rc=$?; for a; do [[ "$a" == */dispatch/rotate.hold ]] && echo "c-903@box-desk $(date +%s)" >"${a%/rotate.hold}/lease"; done; return "$rc"; }
EOF
act DRY_RUN=0 BASH_ENV="$T/rm-cas.sh" >"$T/o" 2>&1; rc=$?
[[ $rc -ne 0 ]] && grep -q ' FAIL FAIL HOLD: the lease reached c-903 only after the [0-9]*s wait (it is c-903@box-desk now, the hold is gone)' "$T/o" &&
  ! grep -q 'keeps acting' "$T/o" "$T/run.log" && grep -q '^do_spl_ask_put .*the lease reached c-903 only after' "$T/run.log" &&
  pass "32. the lease names the failover once the hold is gone: no 'c-902 keeps acting' line or alert" ||
  fail "32. late CAS rc=$rc $(cat "$T/o") $(cat "$T/run.log" 2>&1)"
! grep -q ERRTRAP "$T/o" && pass "32. no stray failing command under the ERR trap" || fail "32. ERRTRAP: $(grep ERRTRAP "$T/o")"

# --- 33. SPL-7073: the standby refresh records the limit dialog its own spawn met --------------
# 20261202T1445Z on a standby box: the master's fresh claude session stopped on
# claude's 'usage limit' menu (FAIL SPAWN + ask), and 51 s later the same run's
# failover refresh picked claude again: a second FAIL SPAWN and ask, because no
# watchdog S2 kind=limit verdict existed yet. Fixed: spl_disp_fail records the
# dialog (lane-rotate/limit.claude, the lane rotation's file) and the refresh
# reads it: the failover logs STANDBY SKIP, spawns nothing, files no ask.
umenu() { sbr; rm -rf "$D/lane-rotate"; printf 'What do you want to do?\n❯ 1. Stop and wait for limit to reset\n  2. Switch to usage credits\n' >"$T/tmux/screen.%2902"; }
nask() { local n; n="$(grep -c '^do_spl_ask_put' "$T/run.log" 2>/dev/null)"; echo "${n:-0}"; }
umenu; act DRY_RUN=0 >"$T/o" 2>&1; rc=$?
mrid="$(awk '$3 == "STANDBY" && $4 == "OK" && $2 ~ /-master$/ {print $2}' "$D/rotate.log" | sed -n 1p)"; frid="${mrid%-master}-failover"
[[ $rc -ne 0 && -n "$mrid" ]] && grep -q " $mrid FAIL FAIL SPAWN: the new session in %2902 is stopped on a 'usage limit' dialog" "$D/rotate.log" &&
  grep -q '^[0-9]* c-902 usage limit$' "$D/lane-rotate/limit.claude" &&
  pass "33. the master's fresh session on claude's usage limit menu: FAIL SPAWN, the dialog recorded in lane-rotate/limit.claude" ||
  fail "33. master rc=$rc: $(cat "$T/o") limit: $(cat "$D/lane-rotate/limit.claude" 2>&1)"
grep -q " $frid STANDBY SKIP c-903 (claude) is due at 7200s, but its successor would be claude too, and claude is on its limit until [0-9T:-]*Z (c-902 SPAWN stopped on a 'usage limit' dialog 0m ago): no refresh" "$D/rotate.log" &&
  [[ "$(grep -c '^spawn ' "$T/spawn.log")" == 1 && -d "$T/proc/103" ]] && ! grep -q "^spawn claude c-903 " "$T/spawn.log" &&
  [[ "$(nask)" == 1 ]] && ! grep -q "ASK_FROM=c-903" "$T/run.log" &&
  pass "33. the failover: STANDBY SKIP (successor would be claude too), no spawn, no second ask" ||
  fail "33. failover: spawns=$(grep -c '^spawn ' "$T/spawn.log") asks=$(nask) $(grep -E 'failover' "$D/rotate.log")"
# the reader: a fresh claude record is named, grok has none; a spent one goes
mkdir -p "$D/lane-rotate"; echo "$(( $(date +%s) - 60 )) c-902 usage limit" >"$D/lane-rotate/limit.claude"
printf '%s\n' 'source "$PROJ_ROOT/src/bash/run/spl-rotate-lib.func.sh"' \
  'LEASE_DIR="$1" spl_rotate_limit_recorded claude' 'LEASE_DIR="$1" spl_rotate_limit_recorded grok' >"$T/rec.sh"
out="$(PROJ_ROOT="$PROJ_ROOT" bash "$T/rec.sh" "$D" 2>&1)"
[[ "$out" == "claude is on its limit until "*" (c-902 SPAWN stopped on a 'usage limit' dialog 1m ago)" ]] &&
  pass "33. spl_rotate_limit_recorded: a fresh claude record is named, grok has none" || fail "33. recorded: '$out'"
echo "$(( $(date +%s) - 21700 )) c-902 usage limit" >"$D/lane-rotate/limit.claude"
out="$(PROJ_ROOT="$PROJ_ROOT" DRY_RUN=0 bash "$T/rec.sh" "$D" 2>&1)"
[[ -z "$out" && ! -e "$D/lane-rotate/limit.claude" ]] &&
  pass "33. CONTROL: a record past ROTATE_CLAUDE_LIMIT_FRESH (21600s) names nothing and is removed" || fail "33. spent: '$out'"
# CONTROL: a Settings Warning on the master records nothing; the failover is refreshed
sbr; rm -rf "$D/lane-rotate"; printf '  Settings Warning\n  ❯ 1. Continue\n    2. Fix with Claude\n' >"$T/tmux/screen.%2902"
act DRY_RUN=0 >"$T/o" 2>&1; rc=$?
[[ ! -e "$D/lane-rotate/limit.claude" ]] && grep -q "FAIL FAIL SPAWN: the new session in %2902 is stopped on a 'Settings Warning' dialog" "$D/rotate.log" &&
  grep -q "^spawn claude c-903 " "$T/spawn.log" && grep -q 'DONE OK standby failover seat refreshed: c-903' "$D/rotate.log" &&
  pass "33. CONTROL: a Settings Warning on the master records no limit; the failover is refreshed" ||
  fail "33. control rc=$rc: $(cat "$T/o")"
rm -rf "$D/lane-rotate"
! grep -q ERRTRAP "$T/o" && pass "33. no stray failing command under the ERR trap" || fail "33. ERRTRAP: $(grep ERRTRAP "$T/o")"

# --- 34. the seed names the live orchestrator (SPL-8642) -------------------------------------
# A brief rendered while a-900 held the orch kept "a-900 = orchestrator"; the
# seat's retire reports went to a-900's unread inbox once c-900 held it again.
cp "$D/briefs/brief-dispatcher-c-902.md" "$T/brief.keep"
printf '%s\n' '- **a-900 = orchestrator**: decides. A post naming a-900 is a-900'"'"'s.' 'Post one line to a-900: "taken".' \
  >"$D/briefs/brief-dispatcher-c-902.md"
seed34() { cat "$D/handoff/$(rid1)-c-902.seed.md" 2>&1; }
world; echo "c-900@box-desk $(date +%s)" >"$D/lease.orch"; act DRY_RUN=0 >"$T/o" 2>&1; s34="$(seed34)"
! grep -q 'a-900' <<<"$s34" && grep -q '^- \*\*c-900 = orchestrator\*\*' <<<"$s34" && grep -q 'Post one line to c-900' <<<"$s34" &&
  grep -q '^`spool-send.sh --to orchestrator` (today c-900)\.$' <<<"$s34" &&
  pass "34. a brief rendered with a-900: the seed names the live holder c-900, the stale id nowhere" || fail "34. local holder: $s34"
world; echo "c-900@sat $(date +%s)" >"$D/lease.orch"; act DRY_RUN=0 >"$T/o" 2>&1; s34="$(seed34)"
! grep -q 'a-900' <<<"$s34" && grep -q '^- \*\*c-900@sat = orchestrator\*\*' <<<"$s34" &&
  pass "34. the holder on another box: the seed names c-900@sat" || fail "34. remote holder: $s34"
world; act DRY_RUN=0 >"$T/o" 2>&1; s34="$(seed34)"
! grep -q 'a-900' <<<"$s34" && grep -q '^- \*\*c-900 = orchestrator\*\*' <<<"$s34" &&
  pass "34. no lease.orch: LEASE_ORCH (c-900) in the seed" || fail "34. lease.conf: $s34"
printf '%s\n' '- **c-900 = orchestrator**: decides.' >"$D/briefs/brief-dispatcher-c-902.md"
world; act DRY_RUN=0 >"$T/o" 2>&1; s34="$(seed34)"
grep -q '^- \*\*c-900 = orchestrator\*\*: decides\.$' <<<"$s34" &&
  pass "34. CONTROL: a brief naming the live orchestrator is kept as it is" || fail "34. control: $s34"
cp "$T/brief.keep" "$D/briefs/brief-dispatcher-c-902.md"
! grep -q ERRTRAP "$T/o" && pass "34. no stray failing command under the ERR trap" || fail "34. ERRTRAP: $(grep ERRTRAP "$T/o")"

# --- 35. the cost of this file (SPL-10288): processes counted, never seconds ---------------------
# the rotation of case 3 ran with a counter in front of six tools
nb="$(grep -cx bash "$T/started")"; nt="$(grep -cvx bash "$T/started")"; nr="$(cat "$T/real.naps" 2>/dev/null | wc -l)"
(( nb > 0 && nb <= 30 && nt <= 20 )) &&
  pass "35. one rotation starts at most 30 bash and 20 date, dirname, basename, getconf, sleep" ||
  fail "35. one rotation started $nb bash and $nt small tools: $(sort "$T/started" | uniq -c | tr '\n' ' ')"
(( nr <= 8 )) && pass "35. at most 8 naps of real seconds in the whole file" || fail "35. $nr naps of real seconds"

echo
(( fails == 0 )) && { echo "dispatch-rotate: all passed"; exit 0; }
echo "dispatch-rotate: $fails failure(s)"; exit 1
