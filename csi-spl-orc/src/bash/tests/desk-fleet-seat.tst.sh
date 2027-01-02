#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_desk_fleet_seat and do_spl_desk_up DESK_PIN_MODE=fleet (spec
#          158 sections 4.3.2 and 10.7, row S2 = T9). A workspace the hub lists
#          for fleet seating with no desk dir on this box gets a desk dir and a
#          pin with no ROOT_KEY_JSON, enrolled with `spool fleet-enrol` signed by
#          the operator workspace's desk of the same box id.
#   1. RED: a listed new workspace -> desk dir, pinned, fleet-enrol called with
#      the desk's own key, signed as the operator desk; no hub-pin, no root key
#   2. 10.7 (c): the live role seats (lease.conf ids) are seated in it; a role
#      seat with no live window and a live non-role window are not
#   3. CONTROL: a workspace that already has a desk dir is not touched
#   4. 10.7 (a): a desk moved to another user is skipped (no dir, no enrol)
#   5. a workspace pinned at the hub with no desk dir here: WARN, skipped
#   6. 10.7 (b): a box claimed by one workspace seats nothing, lists nothing
#   7. a box the operator has not listed (403 fleet_box_not_listed): rc 0, nothing
#   8. no live role seat: the desk is still enrolled and pinned, no agent dir
#  8b. a failed enrol (dir, no pin) is resumed by the next tick (R7 W1)
#   9. DRY_RUN=1 lists but makes no dir; a second real run seats nothing new
#  10. DESK_PIN_MODE=fleet refuses a ROOT_KEY_JSON; an unknown mode is refused
#  11. the desk-reconcile cron's fleet step ships off; DESK_FLEET_SEAT=1 runs it
#  12. SPL-6856: a role seat whose do_spl_desk_up fails on a late announce gets
#      ONE more roster read (DESK_RECHECK_SECS): announced -> INFO, rc 0, no
#      second do_spl_desk_up; still absent -> FAIL, rc 1
#  13. SPL-7916: a workspace the box's never_workspaces lists gets no desk dir,
#      no enrolment and no seat here, also by a hand DESK_PIN_MODE=fleet; a pin
#      older than the limit is left as it is; limits that do not read enrol
#      nothing, rc 1; nor does a check that is missing or fails with any code
#      but 1, and pairs jq only half wrote are dropped whole. SPL-5030: a
#      private overlay that is missing, empty or unreadable is such limits too,
#      and the log names the file; one with no box_pick section is no limit
#  14. SPL-5030: DESK_SIDECAR=service, the box's real service script (hub-ws.sh)
#      holding the connections: the new desk is pinned and its role seats are
#      seated over the service's ONE connection, no sidecar of ours, no sign-in
#      relay; control: unset, our sidecar starts with the relay as before
#  15. ...a service that does not connect: rc 1, the desk stays pinned
#  16. the closing line counts the skipped workspaces by reason, names none
#  17. desk-fleet-seat-cron.sh: that action only, a lock, rc 1, the refusals
#  18. SPL-5030: a run killed before its last role seat has its dir is finished
#      by the next tick, with the seats that run named; never in a workspace
#      barred or unpinned since, and a seat removed after a whole run stays out
#  19. the cost, counted in processes, never seconds (SPL-10288): every shell
#      sources only the run files in DFS_RUN, and none it needs is missing.
#      CONTROLS: a seat with every run file is counted; a limits reader that is
#      not loaded looks like "limits do not read" but is logged as missing
# A sandbox state dir under $T, a fake spool binary (keygen, fleet-workspaces,
# fleet-enrol; anything else fails), no hub, no tmux. Synthetic slugs only.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
trap 'rm -rf "$T"' EXIT

# this box's private overlay, with no box_pick section: no limit of its own
export SPL_PRIVATE_CNF="$T/overlay.yaml"; echo 'workspaces:' >"$SPL_PRIVATE_CNF"
ST="$T/state/prd"
OPD="$ST/desk/t1/box-desk"
CALLS="$T/calls"
FAKE="$T/fake-spool"
cat >"$FAKE" <<'EOF_FAKE'
#!/bin/bash
echo "tenant=$SPOOL_TENANT box=$SPOOL_BOX_ID keys=$SPOOL_KEYS_DIR args=$*" >>"$CALLS"
case "$1" in
  keygen)
    mkdir -p "$SPOOL_KEYS_DIR"
    python3 -c 'import os,base64,sys; k=os.urandom(64); open(sys.argv[1],"w").write(base64.b64encode(k).decode()+"\n"); print(base64.b64encode(k[32:]).decode())' \
      "$SPOOL_KEYS_DIR/box-$SPOOL_BOX_ID.key" ;;
  fleet-workspaces)
    [[ -n "${FAKE_DOWN:-}" ]] && { echo 'spool: GET /v1/fleet/workspaces: 503 unavailable' >&2; exit 1; }
    [[ -n "${FAKE_UNLISTED:-}" ]] && { echo 'spool: GET /v1/fleet/workspaces: 403 fleet_box_not_listed: box box-desk is not a fleet desk box' >&2; exit 1; }
    printf '%b' "${FAKE_LIST:-}" ;;
  fleet-enrol)
    [[ -n "${FAKE_ENROL_FAIL:-}" ]] && { echo 'spool: POST /v1/fleet/enrol: 503 unavailable' >&2; exit 1; }
    [[ "$2" == --tenant && "$4" == --new-key && -s "$5" ]] || { echo "bad fleet-enrol $*" >&2; exit 1; }
    echo "enrolled $SPOOL_BOX_ID on $3" ;;
  hub-run) # stays up until $STOP
    echo "hub-run tenant=$SPOOL_TENANT relay=${SPOOL_SIGNIN_RELAY_CMD-unset}" >>"$CALLS.hub"
    for ((i = 0; i < 600; i++)); do [[ -e "$STOP" ]] && exit 0; sleep 0.1; done ;;
  *) echo "fake spool: unexpected $1" >&2; exit 1 ;;
esac
EOF_FAKE
chmod +x "$FAKE"

# DFS_RUN (SPL-10288): the run files the seat path reaches. All 884 cost about 0.5
# to 1.5 s in each of some 45 shells below. DFS_RUN="" = every run file. A function
# no sourced file has goes to $DFS_T/missing, a run file's dirname start to
# $T/dirname (19). DFS_NO_READER=1 plays a limits reader that is not loaded (19).
DFS_RUN="spl-desk-fleet-seat spl-desk-pin spl-desk-up"
mkdir -p "$T/bin"; printf '#!/bin/sh\necho "$*" >>%q\nexec %q "$@"\n' "$T/dirname" "$(command -v dirname)" >"$T/bin/dirname"
chmod +x "$T/bin/dirname"
cat >"$T/load.sh" <<'EOF_LOAD'
command_not_found_handle() { [[ "$1" != @(_spl|spl|do)_* ]] || echo "$1" >>"$DFS_T/missing"; echo "$1: command not found" >&2; return 127; }
dfs_runs=("$PROJ_PATH"/src/bash/run/*.func.sh)
[[ -z "$DFS_RUN" ]] || { read -ra dfs_runs <<<"$DFS_RUN"; dfs_runs=("${dfs_runs[@]/#/$PROJ_PATH/src/bash/run/}"); dfs_runs=("${dfs_runs[@]/%/.func.sh}"); }
for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh "${dfs_runs[@]}"; do source "$f" || exit 97; done
[[ -z "${DFS_NO_READER:-}" ]] || spl_box_limits() { command_not_found_handle spl_box_limits; }
EOF_LOAD
DFS=(PATH="$T/bin:$PATH" DFS_RUN="$DFS_RUN" DFS_T="$T")

# the operator workspace's pinned desk on this box (it signs the list)
mkdir -p "$OPD/keys" "$OPD/spool"
python3 -c 'import os,base64; print(base64.b64encode(os.urandom(64)).decode())' >"$OPD/keys/box-box-desk.key"
echo op-pub >"$OPD/pinned"

LIST_ALL='ws-new\nws-old\nws-moved\nws-pinned pinned\nt1 pinned\n'

# seat <env assignments...>: one do_spl_desk_fleet_seat in the sandbox
seat() {
  ( cd "$T" && env -u AGENT_ID -u SPOOL_AGENT_ID -u MCP_BOT_AGENT_ID -u TMUX_PANE -u CLE_TMUX_PANE \
      -u ROOT_KEY_JSON -u SPOOL_JOIN_TOKEN -u SPOOL_DESK_USER -u SPOOL_BOX_TAG -u DESK_PIN_MODE \
      PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" SPL_STATE_DIR="$ST" SPL_CNF=/dev/null SPOOL_TEST=1 \
      SPL_ORG_APP="$(basename "$PROJ_ROOT" | sed 's/-orc$//')" FAKE="$FAKE" CALLS="$CALLS" WAITS="$T/waits" \
      SPOOL_AGENT_USER="$(id -un)" SPOOL_BOX_USER="$(id -un)" \
      LEASE_ORCH=c-001 LEASE_MASTER=c-002 LEASE_FAILOVER=c-003 LEASE_CONF=/dev/null \
      ENV=prd TENANT_ID=t1 DESK_BOX=box-desk DESK_NOTIFY_CMD=off DESK_WAIT_SECS=0 DRY_RUN=0 "${DFS[@]}" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    do_require_bin() { return 0; }
    source "$DFS_T/load.sh"
    source "$PROJ_PATH/src/bash/features/spawn-agents/lib/spool-env.inc.sh"
    do_spl_desk_cnf() { SPL_HUB_URL=https://hub.example.com SPL_WUI_URL=https://example.com; return 0; }
    spl_host_spool() { SPL_SPOOL="$FAKE"; return 0; }
    spl_desk_up_caller_ok() { return 0; }
    # CUT=<step>:<agent>: kill -9 the run there: cap (no dir, no pin yet) or
    # connect (the seat has its dir, the desk its pin)
    cut() { [[ "${CUT:-}" != "$1" ]] || kill -9 $$ "$BASHPID"; }
    spl_desk_cap_check() { cut "cap:$5"; return 0; }
    spl_desk_mute() { :; }
    spl_desk_purge_pokes() { :; }
    [[ -n "${REAL_SIDECAR:-}" ]] || spl_desk_sidecar() { cut "connect:$agent"; SPL_DESK_PID=4242; return 0; }
    spl_desk_signin_relay_cmd() { echo relay-cmd; }
    # <agent> <secs> per read; ROSTER_LATE answers only the second read (any
    # wait but do_spl_desk_up'"'"'s DESK_WAIT_SECS), ROSTER_NEVER answers none
    spl_desk_wait_roster() {
      echo "$3 $4" >>"$WAITS"
      [[ " ${ROSTER_NEVER:-} " == *" $3 "* ]] && return 1
      [[ " ${ROSTER_LATE:-} " == *" $3 "* && "$4" == "$DESK_WAIT_SECS" ]] && return 1
      return 0
    }
    spl_desk_show_pane() { :; }
    spl_desk_live_agents() { local a; for a in ${LIVE:-}; do echo "$a"; done; }
    spl_desk_moved_to() { [[ " ${MOVED_WS:-} " == *" $1 "* ]] && { printf "other-user\tentered\n"; return 0; }; return 1; }
    [[ -n "${NEVER_RC:-}" ]] && spl_desk_ws_never() { return "$NEVER_RC"; }
    do_spl_desk_fleet_seat' 2>&1 )
}
reset() { rm -rf "$ST/desk/ws-"* "$T/wsbase"; : >"$CALLS"; mkdir -p "$ST/desk/ws-old/box-desk/spool"; echo old-pub >"$ST/desk/ws-old/box-desk/pinned"; }
calls() { cat "$CALLS" 2>/dev/null; }
ND="$ST/desk/ws-new/box-desk"

# --- 1 + 2 + 3 + 4 + 5: one tick over the full list -------------------------------
reset
out=$(seat FAKE_LIST="$LIST_ALL" LIVE="c-001 c-002 c-077" MOVED_WS=ws-moved); rc=$?
[[ $rc -eq 0 && -s "$ND/pinned" && -s "$ND/keys/box-box-desk.key" ]] &&
  pass "a listed new workspace gets a desk dir and a pin with no ROOT_KEY_JSON (rc 0)" ||
  fail "new workspace not pinned (rc=$rc): $out"
[[ "$(calls)" == *"tenant=t1 box=box-desk keys=$OPD/keys args=fleet-enrol --tenant ws-new --new-key $ND/keys/box-box-desk.key"* ]] &&
  pass "…enrolled with spool fleet-enrol of its own key, signed as the t1 desk of the same box id" ||
  fail "no fleet-enrol of ws-new signed by the t1 desk: $(calls)"
[[ "$(calls)" != *hub-pin* && "$(calls)" != *hub-sync* && "$(calls)" != *" join "* ]] &&
  pass "…and no hub-pin, hub-sync or join was called" || fail "a root-key or join path ran: $(calls)"
[[ -d "$ND/spool/c-001/inbox" && -d "$ND/spool/c-002/inbox" && "$out" == *"OK c-001 is seated on box-desk in ws-new"* && "$out" == *"OK c-002 is seated on box-desk in ws-new"* ]] &&
  pass "10.7 (c): the live role seats c-001 and c-002 are seated in the new desk" || fail "role seats not seated: $(ls "$ND/spool" 2>&1); $out"
[[ ! -e "$ND/spool/c-003" && ! -e "$ND/spool/c-077" ]] &&
  pass "CONTROL a role seat with no live window (c-003) and a live non-role window (c-077) are not seated" ||
  fail "seated more than the live role seats: $(ls "$ND/spool")"
[[ "$(calls)" != *"--tenant ws-old"* && "$(cat "$ST/desk/ws-old/box-desk/pinned")" == old-pub && ! -e "$ST/desk/ws-old/box-desk/spool/c-001" ]] &&
  pass "CONTROL a workspace that already has a desk dir is not touched" || fail "ws-old touched: $(calls)"
[[ ! -e "$ST/desk/ws-moved" && "$(calls)" != *"--tenant ws-moved"* && "$out" == *"desk box-desk of ws-moved"*"other-user's state root"* ]] &&
  pass "10.7 (a): a desk moved to another user is skipped: no dir, no enrol, one INFO line" ||
  fail "moved desk not skipped: $out"
[[ ! -e "$ST/desk/ws-pinned" && "$out" == *"WARN box-desk is pinned in ws-pinned"* ]] &&
  pass "a workspace pinned at the hub with no desk dir here is skipped with a WARN" || fail "pinned/no-dir case: $out"
[[ "$(calls)" != *"--tenant t1"* && "$out" == *"OK fleet seat on box-desk (prd): 1 new workspace desk(s)"* ]] &&
  pass "…the operator workspace itself is not enrolled, and the summary counts 1 new desk" || fail "summary: $out"

# --- 9. idempotent: a second real run seats nothing new ---------------------------
: >"$CALLS"
out=$(seat FAKE_LIST="$LIST_ALL" LIVE="c-001 c-002" MOVED_WS=ws-moved); rc=$?
[[ $rc -eq 0 && "$(calls)" != *fleet-enrol* && "$out" == *": 0 new workspace desk(s)"* ]] &&
  pass "a second run with the desk dir present enrols nothing" || fail "second run (rc=$rc): $out / $(calls)"

# --- 6. 10.7 (b): a claimed box seats nothing ------------------------------------
reset
mkdir -p "$T/wsbase"; echo ws-own >"$T/wsbase/claim"
out=$(seat SPL_WS_BASE="$T/wsbase" FAKE_LIST="$LIST_ALL" LIVE="c-001"); rc=$?
[[ $rc -eq 0 && ! -e "$ND" && -z "$(calls)" && "$out" == *"belongs to workspace 'ws-own' alone"* ]] &&
  pass "10.7 (b): a box claimed by one workspace seats nothing and lists nothing (rc 0)" || fail "claimed box (rc=$rc): $out / $(calls)"

# --- 7. an unlisted box: rc 0, nothing -------------------------------------------
reset
out=$(seat FAKE_UNLISTED=1 LIVE="c-001"); rc=$?
[[ $rc -eq 0 && ! -e "$ND" && "$out" == *"is not a fleet desk box in prd"* ]] &&
  pass "a box the operator has not listed (403 fleet_box_not_listed) seats nothing, rc 0" || fail "unlisted (rc=$rc): $out"

# --- 8. no live role seat: enrol only --------------------------------------------
reset
out=$(seat FAKE_LIST='ws-new\n' LIVE="c-077"); rc=$?
[[ $rc -eq 0 && -s "$ND/pinned" && "$(calls)" == *"--tenant ws-new"* && -z "$(ls "$ND/spool" 2>/dev/null)" ]] &&
  pass "no live role seat: the desk is still enrolled and pinned, with no agent dir" || fail "enrol-only (rc=$rc): $out"

# --- 8b. R7 W1: a failed enrol leaves a dir and no pin; the next tick resumes it -
for live in c-077 c-001; do
  reset
  out=$(seat FAKE_LIST='ws-new\n' LIVE="$live" FAKE_ENROL_FAIL=1); rc=$?
  [[ $rc -eq 1 && -d "$ND" && ! -s "$ND/pinned" && "$out" == *"FAIL fleet seat on box-desk"* ]] &&
    pass "W1 (live: $live): a failed fleet-enrol leaves a dir with no pin, rc 1 and a FAIL summary" || fail "W1 first tick (live: $live, rc=$rc): $out"
  : >"$CALLS"
  out=$(seat FAKE_LIST='ws-new\n' LIVE="$live"); rc=$?
  [[ $rc -eq 0 && -s "$ND/pinned" && "$(calls)" == *"fleet-enrol --tenant ws-new"* && "$out" == *"has a dir and no pin here"* ]] &&
    pass "W1 (live: $live): the next tick resumes that desk and pins it" || fail "W1 second tick (live: $live, rc=$rc): $out / $(calls)"
done

# --- 9b. DRY_RUN=1 ---------------------------------------------------------------
reset
out=$(seat DRY_RUN=1 FAKE_LIST='ws-new\n' LIVE="c-001"); rc=$?
[[ $rc -eq 0 && ! -e "$ND" && "$(calls)" != *fleet-enrol* && "$out" == *"DRY_RUN would: make desk box-desk of ws-new"* ]] &&
  pass "DRY_RUN=1 lists, names the new desk and makes nothing" || fail "dry run (rc=$rc): $out"

# --- 10. DESK_PIN_MODE=fleet refusals (do_spl_desk_up directly) ------------------
reset
KJ="$T/rk.json"; (umask 077; echo '{"root_private_key":"x"}' >"$KJ")
out=$( ( cd "$T" && env PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" SPL_STATE_DIR="$ST" SPL_CNF=/dev/null SPOOL_TEST=1 \
    SPL_ORG_APP="$(basename "$PROJ_ROOT" | sed 's/-orc$//')" FAKE="$FAKE" CALLS="$CALLS" SPOOL_AGENT_USER="$(id -un)" SPOOL_BOX_USER="$(id -un)" \
    ENV=prd "${DFS[@]}" bash -c '
  do_log() { echo "$*"; }
  source "$DFS_T/load.sh"
  SPL_SPOOL="$FAKE"
  DESK_FLEET_OP_TENANT=t1 DESK_PIN_MODE=fleet spl_desk_pin "$1/desk/ws-new/box-desk" box-desk ws-new https://hub.example.com "$2"; echo "rc1=$?"
  DESK_PIN_MODE=bogus spl_desk_pin "$1/desk/ws-new/box-desk" box-desk ws-new https://hub.example.com ""; echo "rc2=$?"
  DESK_PIN_MODE=fleet spl_desk_pin "$1/desk/ws-new/box-desk" box-desk ws-new https://hub.example.com ""; echo "rc3=$?"
' _ "$ST" "$KJ" 2>&1 ) )
[[ "$out" == *"takes no ROOT_KEY_JSON"*"rc1=1"* && ! -e "$ND/pinned" ]] &&
  pass "DESK_PIN_MODE=fleet refuses a ROOT_KEY_JSON" || fail "fleet + root key: $out"
[[ "$out" == *"DESK_PIN_MODE must be root or fleet, got: 'bogus'"*"rc2=1"* ]] &&
  pass "an unknown DESK_PIN_MODE is refused" || fail "bogus mode: $out"
[[ "$out" == *"needs DESK_FLEET_OP_TENANT"*"rc3=1"* ]] &&
  pass "DESK_PIN_MODE=fleet with no operator workspace is refused" || fail "no op tenant: $out"

# --- 12. SPL-6856: the second roster read ----------------------------------------
reset; : >"$T/waits"
out=$(seat FAKE_LIST='ws-new\n' LIVE="c-001 c-002" ROSTER_LATE=c-002 DESK_RECHECK_SECS=7); rc=$?
[[ $rc -eq 0 && "$out" == *"FAIL c-002 is not announced on box-desk within 0s"* &&
   "$out" == *"INFO c-002 WAS announced in ws-new on box-desk on the second read"* &&
   "$out" != *"FAIL could not seat"* && "$out" == *"OK fleet seat on box-desk (prd): 1 new workspace desk(s)"* ]] &&
  pass "SPL-6856: a late announce answered on the second roster read is an INFO line and rc 0" ||
  fail "late announce (rc=$rc): $out"
[[ "$(grep -c '^c-002 ' "$T/waits")" == 2 && "$(grep -c '^c-002 7$' "$T/waits")" == 1 && "$(grep -c '^c-001 ' "$T/waits")" == 1 ]] &&
  pass "…the retry is one roster read of DESK_RECHECK_SECS, not another do_spl_desk_up" ||
  fail "roster reads: $(tr '\n' ',' <"$T/waits")"
reset; : >"$T/waits"
out=$(seat FAKE_LIST='ws-new\n' LIVE="c-001 c-002" ROSTER_NEVER=c-002); rc=$?
[[ $rc -eq 1 && "$out" == *"FAIL could not seat c-002 in ws-new on box-desk"* && "$out" != *"c-002 WAS announced"* &&
   "$out" == *"FAIL fleet seat on box-desk"* && "$(grep -c '^c-002 20$' "$T/waits")" == 1 ]] &&
  pass "CONTROL a seat still absent on the second read (default 20 s) stays FAIL, rc 1" ||
  fail "never announced (rc=$rc): $out / $(tr '\n' ',' <"$T/waits")"

# --- 13. SPL-7916: never_workspaces keeps the box's seat out of a workspace -------
XD="$ST/desk/ws-x/box-desk"
limits() { printf 'env:\n  box:\n    pick:\n      per_box: %s\n' "$1" >"$T/limits.yaml"; }
LX=(BOX_PICK_CNF="$T/limits.yaml" FAKE_LIST='ws-x\nws-new\n')
for live in c-001 c-077; do
  reset; limits '{box-desk: {never_workspaces: [ws-x]}}'
  out=$(seat "${LX[@]}" LIVE="$live"); rc=$?
  [[ $rc -eq 0 && ! -e "$XD" && "$(calls)" != *"--tenant ws-x"* && "$out" == *"ws-x never runs on box-desk (its never_workspaces)"* ]] &&
    pass "13. (live: $live) a workspace in the box's never_workspaces: no desk dir, no enrolment, rc 0" || fail "13. listed (live: $live, rc=$rc): $out / $(calls)"
  [[ -s "$ND/pinned" && "$out" == *": 1 new workspace desk(s)"* ]] &&
    pass "13. (live: $live) CONTROL the next workspace of the list is seated" || fail "13. next workspace (live: $live): $out"
done
reset; limits '{box-other: {never_workspaces: [ws-x]}, box-desk: {max_lanes: 3}}'
out=$(seat "${LX[@]}" LIVE="c-001"); rc=$?
[[ $rc -eq 0 && -s "$XD/pinned" ]] && pass "13. CONTROL another box's list, or a box with no list, keeps nothing out" || fail "13. other box (rc=$rc): $out"
reset; limits '{box-desk: {never_workspaces: [ws-old]}}'
out=$(seat BOX_PICK_CNF="$T/limits.yaml" FAKE_LIST='ws-old pinned\n' LIVE="c-001"); rc=$?
[[ $rc -eq 0 && "$(cat "$ST/desk/ws-old/box-desk/pinned")" == old-pub && ! -e "$ST/desk/ws-old/box-desk/spool/c-001" ]] &&
  pass "13. a pin older than the limit is left as it is: not removed, nothing seated" || fail "13. old pin (rc=$rc): $out"
for bad in '{box-desk: {never_workspaces: ws-x}}' '[box-desk]' missing; do
  reset; limits "$bad"; [[ $bad != missing ]] || rm -f "$T/limits.yaml"
  out=$(seat "${LX[@]}" LIVE="c-001"); rc=$?
  [[ $rc -eq 1 && ! -e "$XD" && ! -e "$ND" && "$(calls)" != *fleet-enrol* && "$out" == *"limits of box-desk do not read"* ]] &&
    pass "13. limits that do not read ($bad) enrol nothing, rc 1" || fail "13. unread limits $bad (rc=$rc): $out"
done
for ok in 'env: {}' 'env: {box: {pick: {per_box: {box-other: {never_workspaces: ws-x}}}}}'; do
  reset; echo "$ok" >"$T/limits.yaml"
  out=$(seat "${LX[@]}" LIVE="c-001"); rc=$?
  [[ $rc -eq 0 && -s "$XD/pinned" ]] && pass "13. CONTROL no limits, or only another box's unread ($ok): enrolled" || fail "13. $ok (rc=$rc): $out"
done
# the overlay alone names ws-x; the cnf has no limit for the box
OV="$T/ov13.yaml"; limits '{}'
ov13() { reset; out=$(seat "${LX[@]}" LIVE="c-001" SPL_PRIVATE_CNF="$OV"); rc=$?; }
printf 'box_pick:\n  - box-desk never_workspaces=ws-x\n' >"$OV"; ov13
[[ $rc -eq 0 && ! -e "$XD" && -s "$ND/pinned" && "$out" == *"1 barred by never_workspaces"* ]] &&
  pass "13. CONTROL the overlay's own list bars ws-x and nothing else" || fail "13. overlay list (rc=$rc): $out"
for gone in missing empty blank unreadable; do
  rm -rf "$OV"
  case $gone in empty) : >"$OV" ;; blank) printf '\n# nothing\n' >"$OV" ;; unreadable) mkdir "$OV" ;; esac # a dir: root reads any file
  ov13
  [[ $rc -eq 1 && ! -e "$XD" && ! -e "$ND" && "$(calls)" != *fleet-enrol* && "$out" == *"private overlay is missing, empty or unreadable: $OV"* && "$out" == *"limits of box-desk do not read"* ]] &&
    pass "13. a private overlay that is $gone: nothing enrolled, rc 1, the file is named" || fail "13. overlay $gone (rc=$rc): $out / $(calls)"
done
reset; limits '{}'
out=$(seat "${LX[@]}" LIVE="c-001" NEVER_RC=7); rc=$?
[[ $rc -eq 1 && ! -e "$XD" && "$(calls)" != *fleet-enrol* && "$out" == *"check of box-desk for workspace ws-x failed (exit 7)"* ]] &&
  pass "13. a check that fails with an odd code enrols nothing, rc 1" || fail "13. odd code (rc=$rc): $out / $(calls)"
# alone <body>: the seat file sourced on its own, ws-x listed for the box
alone() {
  env PROJ_PATH="$PROJ_ROOT" BOX_PICK_CNF="$T/limits.yaml" T="$T" ENV=prd DESK_FLEET_OP_TENANT=t1 NEVER_RC="${NEVER_RC:-}" bash -c '
    do_log() { echo "$*"; }; spl_desk_dir() { echo "$T/none"; return 1; }; spl_desk_moved_to() { return 1; }
    source "$PROJ_PATH/src/bash/run/spl-desk-fleet-seat.func.sh"
    [[ -z "$NEVER_RC" ]] || spl_desk_ws_never() { return "$NEVER_RC"; }
    '"$1"'; echo "rc=$?"' 2>&1
}
limits '{box-desk: {never_workspaces: [ws-x]}}'
out="$(alone 'spl_desk_fleet_seat_one t1 ws-x - box-desk https://hub.example.com 1')"
[[ "$out" == *"ws-x never runs on box-desk"*"rc=0" && "$out" != *"DRY_RUN would"* ]] &&
  pass "13. the seat file sourced on its own loads the check: a listed workspace is not enrolled" || fail "13. sourced alone: $out"
out="$(alone 'spl_desk_fleet_enrol "$T/none" box-desk ws-x https://hub.example.com ""')"
[[ "$out" == *"ws-x never runs on box-desk"*"rc=1" ]] && pass "13. so does its hand enrolment" || fail "13. enrol alone: $out"
out="$(NEVER_RC=7 alone 'spl_desk_fleet_enrol "$T/none" box-desk ws-x https://hub.example.com ""')"
[[ "$out" == *"failed (exit 7)"*"rc=1" ]] && pass "13. an odd code refuses the hand enrolment" || fail "13. enrol odd code: $out"
out="$(PROJ_PATH="$PROJ_ROOT" bash -c 'source "$PROJ_PATH/lib/bash/funcs/spl-desk-never-ws.func.sh"
  spl_box_limits() { echo "{\"box-b\":{\"never_workspaces\":[\"ws-1\"]},\"box-a\":{\"never_workspaces\":123}}"; }
  spl_desk_never_pairs box-a')"
[[ "$out" == "* box-a" ]] && pass "13. pairs jq only half wrote are dropped whole" || fail "13. half written pairs: $out"
reset; limits '{box-desk: {never_workspaces: [ws-x]}}'
out=$( ( cd "$T" && env PROJ_PATH="$PROJ_ROOT" SPL_STATE_DIR="$ST" SPOOL_TEST=1 FAKE="$FAKE" CALLS="$CALLS" ENV=prd BOX_PICK_CNF="$T/limits.yaml" "${DFS[@]}" bash -c '
  do_log() { echo "$*"; }
  source "$DFS_T/load.sh"
  SPL_SPOOL="$FAKE"
  DESK_FLEET_OP_TENANT=t1 DESK_PIN_MODE=fleet spl_desk_pin "$1/desk/ws-x/box-desk" box-desk ws-x https://hub.example.com ""; echo "rc=$?"
' _ "$ST" 2>&1 ) )
[[ "$out" == *"ws-x never runs on box-desk"*"rc=1"* && ! -e "$XD/pinned" && "$(calls)" != *fleet-enrol* ]] &&
  pass "13. a hand DESK_PIN_MODE=fleet of a listed workspace is refused before a key is made" || fail "13. hand enrol: $out / $(calls)"

# --- 14 + 15 + 16. SPL-5030: the box's service holds the connection --------------
export STOP="$T/stop"; HUBS="$CALLS.hub"; SVC="$APP_ROOT/csi-spl-iac/cnf/box-os/hub-ws.sh" H="$T/home"
mkdir -p "$H/.spool" "$H/.local/share/csi-spl" "$T/state/prd/bin"
ln -s "$T/state" "$H/.local/share/csi-spl/cloud"; cp "$FAKE" "$T/state/prd/bin/spool"
printf 'SPOOL_BOX_ID=box-desk SPOOL_TENANT=t1 SPOOL_HUB_URL=https://hub.example.com SPOOL_ROOT=%s\n' "$T/own" >"$H/.spool/env"
svc_ready() { # 0 once STOP exists, or every live hub-run.pid has finished exec'ing to hub-run with its SPOOL_ROOT
  [[ -e "$STOP" ]] && return 0
  local pidf p d
  for pidf in "$ST"/desk/*/box-desk/spool/.hub/hub-run.pid; do
    [[ -r "$pidf" ]] || continue; p="$(cat "$pidf" 2>/dev/null)"
    [[ "$p" =~ ^[0-9]+$ ]] && ! pid_gone "$p" || continue
    d="${pidf%/spool/.hub/hub-run.pid}/spool"
    [[ "$(tr '\0' ' ' 2>/dev/null <"/proc/$p/cmdline")" == *" hub-run"* &&
      "$(sed -zn 's/^SPOOL_ROOT=//p' 2>/dev/null <"/proc/$p/environ" | tr -d '\0')" -ef "$d" ]] || return 1
  done; return 0
}
svc_settled() {
  local p; p="$(cat "$ND/spool/.hub/hub-run.pid" 2>/dev/null)"
  [[ -z "${SVC_PID:-}" ]] || ! kill -0 "$SVC_PID" 2>/dev/null || [[ ! "$p" =~ ^[0-9]+$ ]] || pid_gone "$p" || [[ -e "$T/svc-rechecked" && -s "$HUBS" ]]
}
service() { # passes of the real service script until $STOP; wait for any started hub-run to exec before the next pass
  local p was; rm -f "$T/svc-rechecked"
  while [[ ! -e "$STOP" ]]; do
    p="$(cat "$ND/spool/.hub/hub-run.pid" 2>/dev/null)"
    [[ "$p" =~ ^[0-9]+$ ]] && ! pid_gone "$p" && svc_ready && was=1 || was=0
    HOME="$H" CALLS="$CALLS" SPOOL_BOX_USER="$(id -un)" WS_HUBS_SKIP=ws-old WS_HUBS_ONCE=1 bash "$SVC"
    wait_event 10 svc_ready || true; (( was )) && : >"$T/svc-rechecked"; sleep 0.2
  done >/dev/null 2>&1
}
stop() {
  [[ -z "${SVC_PID:-}" ]] || wait_event 10 svc_settled || true; : >"$STOP"; wait
  local p; for p in $(cat "$ST"/desk/*/box-desk/spool/.hub/hub-run.pid 2>/dev/null); do [[ "$p" =~ ^[0-9]+$ ]] && wait_event 5 pid_gone "$p" || true; done
  rm -f "$STOP" "$T/svc-rechecked"; SVC_PID=
}
RS=(REAL_SIDECAR=1 FAKE_LIST='ws-new\n' LIVE="c-001 c-002")
reset; : >"$HUBS"; service & SVC_PID=$!
out=$(seat "${RS[@]}" DESK_SIDECAR=service DESK_SERVICE_WAIT_SECS=30); rc=$?; stop
[[ $rc -eq 0 && -s "$ND/pinned" && "$out" == *"OK c-001 is seated"* && "$out" == *"OK c-002 is seated"* && "$out" == *"the box's service holds the connection"* ]] &&
  pass "14. DESK_SIDECAR=service: the new desk is pinned, its role seats are seated over the service's connection" || fail "14. service (rc=$rc): $out"
[[ "$(cat "$HUBS")" == "hub-run tenant=ws-new relay=unset" && "$out" != *"started the hub-run sidecar"* ]] &&
  pass "14. ...exactly one connection, the service's, and the relay command is never set" || fail "14. connections: $(cat "$HUBS")"
reset; : >"$HUBS"
out=$(seat "${RS[@]}"); rc=$?; stop
[[ $rc -eq 0 && "$(cat "$HUBS")" == "hub-run tenant=ws-new relay=relay-cmd" && "$out" == *"started the hub-run sidecar"* ]] &&
  pass "14. CONTROL unset: one sidecar of our own, with the relay, as before" || fail "14. control (rc=$rc): $(cat "$HUBS"); $out"
reset; : >"$HUBS"
out=$(seat "${RS[@]}" DESK_SIDECAR=service DESK_SERVICE_WAIT_SECS=0 ROSTER_NEVER="c-001 c-002"); rc=$?
[[ $rc -eq 1 && -s "$ND/pinned" && -d "$ND/spool/c-002/inbox" && ! -s "$HUBS" && "$out" == *"service has not connected box-desk to ws-new"* ]] &&
  pass "15. no connection in time: rc 1 and no sidecar; the pin and the seats stay for the service" || fail "15. late service (rc=$rc): $out"
reset; out=$(seat "${RS[@]}" DESK_SIDECAR=other); rc=$?
[[ $rc -eq 1 && ! -e "$ND" && -z "$(calls)" ]] && pass "15. an unknown DESK_SIDECAR is refused before the hub is read" || fail "15. bad switch (rc=$rc): $out"
reset; limits '{box-desk: {never_workspaces: [ws-x]}}'
out=$(seat BOX_PICK_CNF="$T/limits.yaml" FAKE_LIST='ws-moved\nws-pinned pinned\nws-x\nws-old\n' MOVED_WS=ws-moved LIVE=c-001); rc=$?
last="$(grep 'fleet seat on' <<<"$out")"
[[ $rc -eq 0 && "$last" == *": 0 new "*"skipped: 1 moved, 1 pinned elsewhere, 1 barred by never_workspaces" && "$last" != *ws-* ]] &&
  pass "16. the closing line counts the skipped by reason and names no workspace" || fail "16. counts (rc=$rc): $last"

# --- 17. desk-fleet-seat-cron.sh ---------------------------------------------------
CO="$T/co/orc"; mkdir -p "$CO/src/bash/scripts" "$CO/lib/bash/funcs"
cp "$PROJ_ROOT/src/bash/scripts/desk-fleet-seat-cron.sh" "$CO/src/bash/scripts/"; cp "$PROJ_ROOT/lib/bash/funcs/spl-cloud-cnf.func.sh" "$CO/lib/bash/funcs/"
printf '#!/bin/bash\necho "$* ENV=$ENV TENANT_ID=$TENANT_ID DESK_SIDECAR=$DESK_SIDECAR DRY_RUN=$DRY_RUN" >>"%s"\nexit "${RUN_RC:-0}"\n' "$T/runs" >"$CO/run"; chmod +x "$CO/run"
printf 'SPOOL_FLEET_ENV=prd\nSPOOL_FLEET_TENANT=t1\n' >"$T/box17.env"
cron17() { : >"$T/runs"; env -u SPOOL_FLEET_ENV -u SPOOL_FLEET_TENANT SPOOL_BOX_ENV="$T/box17.env" DESK_FLEET_SEAT_LOCK="$T/l17" "$@" 2>&1; }
S17="$CO/src/bash/scripts/desk-fleet-seat-cron.sh"
out=$(cron17 bash "$S17"); rc=$?
[[ $rc -eq 0 && "$(cat "$T/runs")" == "-a do_spl_desk_fleet_seat ENV=prd TENANT_ID=t1 DESK_SIDECAR=service DRY_RUN=0" ]] &&
  pass "17. the cron runs do_spl_desk_fleet_seat alone, with DESK_SIDECAR=service" || fail "17. cron (rc=$rc): $out / $(cat "$T/runs")"
out=$(cron17 RUN_RC=1 bash "$S17"); rc=$?; [[ $rc -eq 1 ]] && pass "17. a failed action is rc 1" || fail "17. rc $rc: $out"
out=$(cron17 flock "$T/l17" bash "$S17"); rc=$?
[[ $rc -eq 0 && ! -s "$T/runs" && "$out" == *"another desk-fleet-seat run holds"* ]] && pass "17. a second run at once leaves" || fail "17. lock (rc=$rc): $out"
out=$(cron17 SPOOL_BOX_ENV=/dev/null bash "$S17"); rc=$?
[[ $rc -eq 2 && ! -s "$T/runs" ]] && pass "17. a box config with no fleet workspace is refused" || fail "17. no tenant (rc=$rc): $out"
mkdir -p "$T/x-wt"; cp -r "$CO" "$T/x-wt/orc"; out=$(cron17 bash "$T/x-wt/orc/src/bash/scripts/desk-fleet-seat-cron.sh"); rc=$?
[[ $rc -eq 2 && ! -s "$T/runs" && "$out" == *"agent worktree"* ]] && pass "17. an agent worktree is refused" || fail "17. worktree (rc=$rc): $out"

# --- 18. SPL-5030: a run that is cut short --------------------------------------
L3=(LIVE="c-001 c-002 c-003") NEWP='ws-new pinned\n'
dirs() { local a; for a in c-001 c-002 c-003; do [[ -d "$ND/spool/$a/inbox" ]] && printf '%s ' "$a"; done; }
cutrun() { reset; seat FAKE_LIST='ws-new\n' "${L3[@]}" CUT="$1" >/dev/null 2>&1; : >"$CALLS"; }
for c in connect:c-001 connect:c-002 connect:c-003; do
  cutrun "$c"; was="$(dirs)"
  out=$(seat FAKE_LIST="$NEWP" LIVE=c-001); rc=$? # after a reboot not every role window is back
  [[ -s "$ND/pinned" && "$was" == *"${c#*:} " && $rc -eq 0 && "$(dirs)" == "c-001 c-002 c-003 " && "$(calls)" != *fleet-enrol* && "$out" == *": 1 new workspace desk(s)"* ]] &&
    pass "18. cut at $c (dirs: $was): the next tick seats the rest, enrols nothing and counts the desk" || fail "18. cut at $c (rc=$rc, was: $was, now: $(dirs)): $out"
done
rm -rf "$ND/spool/c-002"; out=$(seat FAKE_LIST="$NEWP" "${L3[@]}"); rc=$?
[[ $rc -eq 0 && "$(dirs)" == "c-001 c-003 " && "$out" == *": 0 new workspace desk(s)"* ]] &&
  pass "18. CONTROL a seat removed after a whole run is not added again" || fail "18. removed seat (rc=$rc, $(dirs)): $out"
cutrun cap:c-001; [[ ! -e "$ND/pinned" ]] || fail "18. cut before the pin left a pin"
out=$(seat FAKE_LIST='ws-new\n' "${L3[@]}"); rc=$?
[[ $rc -eq 0 && -s "$ND/pinned" && "$(dirs)" == "c-001 c-002 c-003 " ]] && pass "18. cut before the pin: the next tick enrols and seats all" || fail "18. before the pin (rc=$rc): $out"
nothing() { # nothing <name> <rc> <text> <env...>: a tick after a cut that adds no seat
  local name="$1" want="$2" text="$3"; shift 3; cutrun connect:c-001
  out=$(seat "${L3[@]}" "$@"); rc=$?
  [[ $rc -eq $want && "$(dirs)" == "c-001 " && "$(calls)" != *fleet-enrol* && "$out" == *"$text"* ]] &&
    pass "18. after a cut, $name: no seat is added, rc $want" || fail "18. $name (rc=$rc, $(dirs)): $out"
}
limits '{box-desk: {never_workspaces: [ws-new]}}'
nothing "the workspace is barred" 0 "1 barred by never_workspaces" FAKE_LIST="$NEWP" BOX_PICK_CNF="$T/limits.yaml"
nothing "a person took the pin off at the hub" 0 ": 0 new workspace desk(s)" FAKE_LIST='ws-new\n'
nothing "the hub does not answer" 1 "FAIL spool fleet-workspaces" FAKE_DOWN=1
nothing "a dry run" 0 "DRY_RUN would: seat c-001 c-002 c-003" FAKE_LIST="$NEWP" DRY_RUN=1

# --- 11. the cron step ------------------------------------------------------------
CRON="$PROJ_ROOT/src/bash/scripts/desk-reconcile-cron.sh"
# The cron's own fleet block, run against a fake ./run: it ships OFF (c-001
# ruling 517093bf), so unset runs nothing and DESK_FLEET_SEAT=1 runs the step.
fleet_block=$(awk '/^if \[ "\$\{DESK_FLEET_SEAT:-/{on=1} on{print} on && /^fi$/{exit}' "$CRON")
FORC="$T/fake-orc"; mkdir -p "$FORC"
printf '#!/bin/bash\necho "run $* ENV=$ENV TENANT_ID=$TENANT_ID DRY_RUN=$DRY_RUN" >>"%s"\n' "$T/cron-calls" >"$FORC/run"
chmod +x "$FORC/run"
cron_fleet() { # cron_fleet <DESK_FLEET_SEAT value or "unset">: the block's calls
  : >"$T/cron-calls"
  ( unset DESK_FLEET_SEAT; [[ "$1" != unset ]] && export DESK_FLEET_SEAT="$1"
    # shellcheck disable=SC2034 # read by the eval'd cron block
    ORC="$FORC" ENV_NAME=prd TENANT=t1 rc=0; say() { :; }
    eval "$fleet_block" ) >/dev/null 2>&1
  cat "$T/cron-calls"
}
[[ -n "$fleet_block" && -z "$(cron_fleet unset)" && -z "$(cron_fleet 0)" ]] &&
  pass "the cron's fleet seat step ships off: DESK_FLEET_SEAT unset or 0 runs nothing" ||
  fail "cron fleet step ran with DESK_FLEET_SEAT unset/0: unset='$(cron_fleet unset)' 0='$(cron_fleet 0)'"
[[ "$(cron_fleet 1)" == "run -a do_spl_desk_fleet_seat ENV=prd TENANT_ID=t1 DRY_RUN=0" ]] &&
  pass "DESK_FLEET_SEAT=1 runs do_spl_desk_fleet_seat from the cron (DRY_RUN=0)" ||
  fail "cron fleet step with DESK_FLEET_SEAT=1: '$(cron_fleet 1)'"
fleet_ln=$(grep -n 'run -a do_spl_desk_fleet_seat' "$CRON" | sed -n '1s/:.*//p')
tick_ln=$(grep -n 'run -a do_spl_dispatch_tick' "$CRON" | sed -n '1s/:.*//p')
[[ -n "$fleet_ln" && -n "$tick_ln" && "$fleet_ln" -lt "$tick_ln" ]] &&
  pass "…before the dispatch tick, so the tick subscribes the new seats in the same run" || fail "cron order: fleet $fleet_ln, tick $tick_ln"

# --- 19. the cost (SPL-10288) -----------------------------------------------------
# other_runs -> how many dirname starts came from a run file not in DFS_RUN
other_runs() { grep -E '/src/bash/run/[^/]+\.func\.sh$' "$T/dirname" | grep -cvE "/(${DFS_RUN// /|})\.func\.sh\$"; }
[[ ! -s "$T/missing" ]] && pass "19. no run file is missing from DFS_RUN" || fail "19. add to DFS_RUN the run file of: $(sort -u "$T/missing" | xargs)"
n="$(other_runs)"
[[ "$n" -eq 0 ]] && pass "19. no shell sourced another run file" || fail "19. $n dirname starts from other run files, want 0: are all run files sourced again?"
reset; out=$(seat DFS_RUN= FAKE_LIST='ws-new\n' LIVE=c-001); rc=$?; n=$(( $(other_runs) - n ))
[[ $rc -eq 0 && $n -gt 0 && -s "$ND/pinned" ]] && pass "19. CONTROL: one seat with every run file: $n such starts, same result" || fail "19. CONTROL: rc=$rc, every run file sourced and $n counted: $out"
reset; limits '{box-desk: {never_workspaces: [ws-x]}}'; mkdir -p "$T/c19"; cp "$T/load.sh" "$T/c19/"
out=$(seat "${LX[@]}" LIVE=c-001 DFS_NO_READER=1 DFS_T="$T/c19"); rc=$?
[[ $rc -eq 1 && "$out" == *"limits of box-desk do not read"* && "$out" != *"ws-x never runs on box-desk"* && "$(cat "$T/c19/missing")" == *spl_box_limits* ]] &&
  pass "19. CONTROL a limits reader not loaded looks like unread limits, lacks the barred reason and is logged as missing" ||
  fail "19. CONTROL no reader (rc=$rc, missing: $(cat "$T/c19/missing" 2>&1)): $out"

exit $(( fails > 0 ))
