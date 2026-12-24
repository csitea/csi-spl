#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: an idle desk tick stays cheap (SPL-9452). On sat a prd tick that
#          changed nothing started ~23,600 processes and used 175 CPU-s
#          (2026-12-24): do_spl_dispatch_subscribe ran a grep or an awk per
#          channel, box and seat, and do_spl_desk_up_all / _up_tenants read the
#          cnf, judged the spool binary and ran chmod -R again for every seat.
#   1. do_spl_dispatch_subscribe on a complete fleet: 20 more channels a workspace start
#      the SAME number of grep, sed and awk (PATH shims count them)
#   2. RED CONTROLS: a missing seat, a legacy row and a dead subscription in
#      ONE of the channels are each still planned / reported
#   3. do_spl_desk_up_all with 4 seats, do_spl_desk_up_tenants with 3 desks of
#      2 seats: the cnf, the binary verdict and chmod -R run once a pass (a
#      chmod -R once a desk), and every seat still reaches its sidecar step
#   4. RED CONTROLS: a dead sidecar is started, a new agent gets private dirs,
#      a new workspace is seated on the next pass; a FAILED step is not
#      remembered (the next seat runs it again); the next pass does it all again
#   5. a do_spl_desk_up with no pass around it remembers nothing
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export SPOOL_TEST=1
unset SPOOL_DESK_BOX SPOOL_BOX_ENV DESK_BOX DESK_SKIP DESK_SEAT SPL_DESK_ONCE

# --- the dispatch plan --------------------------------------------------------
mkdir -p "$T/bin" "$T/proc" "$T/subs" "$T/spool/dispatch"
for b in grep sed awk; do
  printf '#!/bin/bash\necho %s >>"$COUNT"\nexec %s "$@"\n' "$b" "$(command -v "$b")" >"$T/bin/$b"
done
chmod +x "$T/bin/"*
printf 'LEASE_FLEET=main\nLEASE_PRIORITY=box-desk,box-two\nLEASE_ORCH=c-001\nLEASE_MASTER=c-002\nLEASE_FAILOVER=c-003\n' >"$T/spool/dispatch/lease.conf"
printf 'CLE-002\tc-002\tclaude\tbox-desk\t2026-10-02T16:35:05Z\n' >"$T/spool/agent-id-aliases.tsv"
for w in w1 w2 w3; do mkdir -p "$T/state/desk/$w/box-desk"; touch "$T/state/desk/$w/box-desk/pinned"; done
subs_file() {  # <file> <channels>
  local c b a
  { for c in $(seq 1 "$2"); do echo "chan|ch$c"; done
    for b in box-desk box-two; do for a in c-001 c-002 c-003; do
      echo "ros|$b|$a"; for c in $(seq 1 "$2"); do echo "sub|ch$c|$b|$a|invite"; done
    done; done; } >"$1"
}
subscribe() {
  : >"$T/count"; : >"$T/calls"
  env PROJ_PATH="$PROJ_ROOT" APP_PATH="$T/repo" SPL_STATE_DIR="$T/state" LEASE_PROC_ROOT="$T/proc" COUNT="$T/count" \
    DISPATCH_SUBS_DIR="$T/subs" DISPATCH_TENANTS="w1 w2 w3" SPOOL_ROOT="$T/spool" ENV=prd CALLS="$T/calls" DRY_RUN=0 \
    PATH="$T/bin:$PATH" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    for f in "$PROJ_PATH"/src/bash/run/spl-dispatch-*.func.sh; do source "$f"; done
    _spl_channel_agent_add_op_run() { echo "add $*" >>"$CALLS"; }
    _spl_channel_agent_remove_op_run() { echo "remove $*" >>"$CALLS"; }
    do_spl_dispatch_subscribe' >"$T/o" 2>&1
}
for w in w1 w2 w3; do subs_file "$T/subs/$w.txt" 2; done
subscribe; rc1=$?; few=$(wc -l <"$T/count")
for w in w1 w2 w3; do subs_file "$T/subs/$w.txt" 22; done
subscribe; rc2=$?; many=$(wc -l <"$T/count")
[[ $rc1 == 0 && $rc2 == 0 && $few -gt 0 && "$many" == "$few" ]] && grep -q '^SUM  w3: 22 channel(s), 22 already right' "$T/o" &&
  pass "1. an idle plan: 6 and 66 channels both start $many grep/sed/awk" ||
  fail "1. the plan starts processes per channel: $few for 6 channels, $many for 66 (rc $rc1 $rc2) $(tail -n 2 "$T/o")"

sed -i '/^sub|ch10|box-two|c-003|/d' "$T/subs/w2.txt"
printf 'sub|ch11|box-desk|CLE-002|invite\nsub|ch12|box-desk|c-777|invite\nsub|ch13|box-two|c-778|invite\n' >>"$T/subs/w2.txt"
subscribe
[[ "$(cat "$T/calls")" == $'add w2 ch10 box-two c-003 1 1\nremove w2 ch11 box-desk CLE-002' ]] &&
  pass "2. one changed workspace: exactly its missing seat is added and its legacy row removed" || fail "2. calls: $(cat "$T/calls")"
[[ "$(grep '^DEAD' "$T/o")" == 'DEAD w2 #ch12 c-777 (no live process on this box; report only)' ]] &&
  pass "2. its dead subscription is reported, the other box's and the legacy row are not" || fail "2. dead: $(grep '^DEAD' "$T/o")"

# --- the seats ----------------------------------------------------------------
# The real do_spl_desk_up_all / _up_tenants / _up; the steps that touch the
# hub, tmux or a process are stubs that log their call.
desk() {  # <action> [VAR=val ...]
  local act="$1"; shift
  : >"$T/calls"
  env -u DESK_AGENT PROJ_PATH="$PROJ_ROOT" APP_PATH="$PROJ_ROOT/.." SPL_STATE_DIR="$T/st" CALLS="$T/calls" ENV=dev \
    SPOOL_ROOT="$T/spool" SPOOL_BOX_ENV="$T/no-box.env" SPOOL_AGENT_USER="$(id -un)" SPOOL_DESK_USER="$(id -un)" \
    SPOOL_BOX_USER="$(id -un)" DESK_NOTIFY_CMD=off DRY_RUN=0 DESK_HUB_CHECK=0 LIVE="c-001 c-002 c-003 c-004" "$@" bash -c '
    set -uo pipefail
    for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh "$PROJ_PATH"/src/bash/run/*.func.sh; do source "$f"; done
    do_log() { echo "$*"; }
    do_require_bin() { :; }
    do_spl_cloud_cnf() { echo cnf >>"$CALLS"; SPL_ORG_APP=csi-spl SPL_CNF=/dev/null SPL_FQDN=example.com; }
    do_spl_desk_cnf() { echo deskcnf >>"$CALLS"; SPL_HUB_URL=https://hub.example.com SPL_WUI_URL=https://example.com; }
    spl_host_spool() {
      echo verdict >>"$CALLS"
      [[ -n "${FAIL_ONCE:-}" && ! -e "$FAIL_ONCE" ]] && { : >"$FAIL_ONCE"; return 1; }
      SPL_SPOOL=/bin/true
    }
    chmod() { [[ "$1" == -R ]] && echo "chmod-R ${*: -1}" >>"$CALLS"; command chmod "$@"; }
    spl_desk_live_agents() { printf "%s\n" $LIVE; }
    spl_desk_up_caller_ok() { :; }
    spl_desk_wait_roster() { :; }
    spl_desk_show_pane() { :; }
    spl_desk_sidecar() {
      if [[ -e "$1/dead" ]]; then rm "$1/dead"; echo "start $3" >>"$CALLS"; else echo "live $3" >>"$CALLS"; fi
      SPL_DESK_PID=1
    }
    '"$act" >"$T/o" 2>&1
}
n() { grep -c "^$1" "$T/calls"; }
mkdesk() { local a; for a in "${@:2}"; do mkdir -p "$T/st/desk/$1/box-desk/spool/$a/inbox"; done; echo k >"$T/st/desk/$1/box-desk/pinned"; }
mkdesk t1 c-001 c-002 c-003
desk do_spl_desk_up_all TENANT_ID=t1 DESK_SEAT=c-004; rc=$?
[[ $rc == 0 && "$(n 'live t1') $(n cnf) $(n deskcnf) $(n verdict) $(n chmod-R)" == "4 1 1 1 1" ]] &&
  pass "3. 4 seats of one desk: one cnf, one desk cnf, one verdict, one chmod -R, 4 sidecar checks" ||
  fail "3. up_all rc=$rc calls: $(sort "$T/calls" | uniq -c | tr '\n' ';') $(tail -n 2 "$T/o")"
[[ -z "$(find "$T/st/desk/t1/box-desk" -perm /077 ! -name up-all.lock)" && -d "$T/st/desk/t1/box-desk/spool/c-004/outbox" ]] &&
  pass "4. a new agent (c-004) is seated and its dirs are private" || fail "4. open: $(find "$T/st/desk/t1/box-desk" -perm /077)"

for w in wa wb wc; do mkdesk "$w" c-001 c-002; done
touch "$T/st/desk/wb/box-desk/dead"
desk do_spl_desk_up_tenants DESK_SKIP_TENANTS=t1; rc=$?
[[ $rc == 0 && "$(n live) $(n cnf) $(n deskcnf) $(n verdict) $(n chmod-R)" == "5 1 1 1 3" ]] &&
  pass "3. 3 desks of 2 seats: one cnf, one desk cnf, one verdict, one chmod -R a desk" ||
  fail "3. up_tenants rc=$rc calls: $(sort "$T/calls" | uniq -c | tr '\n' ';') $(tail -n 2 "$T/o")"
[[ "$(n 'start wb')" == 1 ]] && pass "4. the dead sidecar of wb is started" || fail "4. wb: $(grep -E '^(start|live)' "$T/calls" | tr '\n' ';')"

mkdesk wd c-001
desk do_spl_desk_up_tenants DESK_SKIP_TENANTS=t1
[[ "$(n 'live wd') $(n deskcnf) $(n verdict) $(n chmod-R)" == "1 1 1 4" ]] &&
  pass "4. the next pass seats the new workspace and does each step in full again" || fail "4. next pass: $(sort "$T/calls" | uniq -c | tr '\n' ';')"

desk do_spl_desk_up_all TENANT_ID=t1 FAIL_ONCE="$T/failed"
[[ "$(n verdict) $(n live)" == "2 3" ]] && grep -q '^FAIL could not seat c-001' "$T/o" &&
  pass "4. a failed verdict fails its seat and the next seat runs it again" || fail "4. failed step: $(sort "$T/calls" | uniq -c | tr '\n' ';')"

desk 'do_spl_desk_up && do_spl_desk_up' TENANT_ID=t1 DESK_BOX=box-desk DESK_AGENT=c-001
[[ "$(n deskcnf) $(n verdict) $(n chmod-R)" == "2 2 2" ]] &&
  pass "5. with no pass around it every do_spl_desk_up does each step" || fail "5. alone: $(sort "$T/calls" | uniq -c | tr '\n' ';')"

echo "desk-tick-process-count: $fails failure(s)"
[ "$fails" -eq 0 ]
