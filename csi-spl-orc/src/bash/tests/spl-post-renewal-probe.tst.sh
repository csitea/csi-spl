#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_post_renewal_probe (SPL-8162, spec 058 post-renewal-probe.md)
# and login-check's kick of it, on a temp root: fixture identity records,
# panes, windows, transcripts and a fake hub lease; the kill, the restore,
# the restart, box-exec, the claude and spool-send are stubbed; every call
# lands in $T/calls.
#   1. healthy box: nothing stopped, nothing restored, the lease never written
#   2. a dead seat (record alive, no process): resumed with ITS OWN session,
#      no stop; a seat off with its window open is dead too; off with no
#      window is gone, never restarted
#   3. a seat parked on a dialog: stopped and resumed; one on the login
#      screen too
#   4. the orch holder stale, its seat dead here: lease taken by
#      compare-and-set, the orch seat restarted FIRST, same holder = kept;
#      the holder on another box: taken, that box asked through box-exec,
#      NOT handed back (still stale there: its age would read fresh); a
#      holder on this box restarted by the run: handed back by
#      compare-and-set; one that is gone: kept
#   5. a live orch holder: never written; stale on the hub but its seat runs
#      fine here: never written; a lost compare-and-set: no hand-back
#   6. two probes: one runs (probe.lock held = skipped, nothing restarted)
#   7. PROBE_VIA=claude: the claude cannot start = the shell probe runs;
#      the claude answers PROBE-DONE = no second run
#  16. SPL-9303: login-check's tick.lock held through the wait: exit 75 and
#      NOT done, by the shell and as the claude's PROBE-DONE 75
#   8. a second run inside the cool-down: nothing restarted (no storm)
#   9. a held-out seat and the caller's own seat: never restarted
#  10. a seat whose session cannot resume: do_spl_agent_restart, said so,
#      with CAUSE=login-reset (one of its causes) and no requester
#  13. the box login not ok: no seat stopped or restarted, the lease not
#      touched, box_login=<verdict> in the report
#  14. dialog words in the seat's own transcript above its idle prompt: ok;
#      the auto-mode offer below it: dialog
#  15. PROBE_VIA=claude: the claude's command names the custom SPOOL_ROOT and
#      state dirs (sudo -u resets the env); under SPOOL_TEST the kick never
#      starts a real probe
#  17. SPL-9360: a scratch tmux server, no TMUX and no SPOOL_TMUX_SOCKET in the
#      environment: the box config's socket is used, live seats with a pane are
#      ok, the restore and the claude's command get the same socket; a live
#      seat with no pane beside one that has one: nopane, stopped and resumed
#      as before; no server or 0 panes with live seats: exit 76, nothing
#      stopped, the lease untouched, said so; no live seat: as before
#  18. SPL-9360: PROBE_VIA=claude, a scratch tmux server: the claude runs in
#      its own window renewal-probe@<tag>, closed when it ends; past its time
#      cap the window is closed and the shell probe runs, said in the report;
#      that window is no seat (not counted, never stopped); no server = no
#      claude started, the shell probe runs, the report says why
#  11. DRY_RUN=1: plans, touches nothing
#  12. login-check's kick: first sha recorded only; a changed sha starts the
#      probe with claude; the replicator's own renewal (fetched.sha) or its
#      checker running starts it with shell; unchanged or a dead login: none
#   RED controls: PROBE_RED=all (every seat judged dead: case 1 fails),
#   PROBE_RED=lease (the lease taken whatever its age: case 5 fails),
#   PROBE_RED=nolock (no probe lock: case 6 fails),
#   PROBE_RED=login (the box login always ok: case 13 fails).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
source "$TEST_DIR/wait-event.inc.sh"
fails=0
export IN_ORC_RUN="spl-post-renewal-probe spl-auth-replica-resume spl-agent-login-check spl-agent-identity-restore spl-dispatch-lease"

mkdir -p "$T/bin" "$T/panes" "$T/turn"
printf '#!/bin/sh\ncat "%s/panes/$1" 2>/dev/null\n' "$T" >"$T/bin/capture"
printf '#!/bin/sh\ncat "%s/turn/$1" 2>/dev/null || echo ok\n' "$T" >"$T/bin/turn"
printf '#!/bin/sh\necho "kill $*" >>"%s/calls"\n' "$T" >"$T/bin/kill"
printf '#!/bin/sh\nfor i in $IDENTITY_RESTORE_IDS; do\n  echo "restore $i sid=$(jq -r .session_id "%s/spool/agents/$i.json") dry=$DRY_RUN" >>"%s/calls"\n  echo "STARTED $i: claude session s in /w"\ndone\n' "$T" "$T" >"$T/bin/restore"
printf '#!/bin/sh\necho "restart $ID dry=$DRY_RUN cause=$CAUSE req=${SPOOL_AGENT_ID:-}${REQ_FROM:-} ev=${WD_EVIDENCE:+set}" >>"%s/calls"\n' "$T" >"$T/bin/restart"
printf '#!/bin/sh\ncat "%s/login"\n' "$T" >"$T/bin/cred"
printf '#!/bin/sh\necho "boxexec $1" >>"%s/calls"\necho "task t-1"\n' "$T" >"$T/bin/bx"
printf '#!/bin/sh\necho "send $*" >>"%s/sends"\n' "$T" >"$T/bin/send"
# the hub lease: read prints lease.json; a write logs and wins unless lease.lose
cat >"$T/bin/lease" <<EOF
#!/bin/bash
if [[ "\$1" == read ]]; then cat "$T/lease.json"; exit 0; fi
echo "lease \$*" >>"$T/calls"
if [[ -e "$T/lease.lose" ]]; then jq -c '.won = false' "$T/lease.json"; exit 0; fi
g=\$((\$3 + 1)); printf '{"holder":"%s","gen":%s,"age_s":0,"won":true}\n' "\$2" "\$g" | tee "$T/lease.json"
EOF
printf '#!/bin/sh\necho "claude: command not found"; exit 127\n' >"$T/bin/claude-dead"
printf '#!/bin/bash\ngrep -q "PROBE_VIA=shell DRY_RUN=0 ./run -a do_spl_post_renewal_probe" <<<"$1" && echo "PROBE-DONE 0"\n' >"$T/bin/claude-ok"
printf '#!/bin/bash\necho "$1" >"%s/prompt"; echo "PROBE-DONE 0"\n' "$T" >"$T/bin/claude-env"
chmod +x "$T/bin/"*

rec() {
  local wt="$T/wt/$1" slug
  mkdir -p "$wt" "$T/spool/agents"
  slug="$(printf '%s' "$wt" | sed 's/[^A-Za-z0-9]/-/g')"
  mkdir -p "$T/home/.claude/projects/$slug"; touch "$T/home/.claude/projects/$slug/s-$1.jsonl"
  printf '{\n "id": "%s",\n "kind": "claude",\n "session_id": "s-%s",\n "worktree": "%s"\n}\n' "$1" "$1" "$wt" >"$T/spool/agents/$1.json"
}
lease() { printf '{"holder":"%s","gen":7,"age_s":%s}\n' "$1" "$2" >"$T/lease.json"; }
reset() {
  rm -rf "$T/spool" "$T/state" "$T/calls" "$T/sends" "$T/panes/"* "$T/turn/"* "${T:?}/wt" "${T:?}/home" "$T/lease.lose"
  mkdir -p "$T/spool" "$T/state"; touch "$T/calls"; echo "ok login fine" >"$T/login"
  rec c-001; rec c-701; rec c-702
  printf 'c-001 live 999999001 %%10\nc-701 live 999999701 %%11\nc-702 live 999999702 %%12\n' >"$T/seats"
  printf 'c-001@box1\nc-701@box1\nc-702@box1\n' >"$T/windows"
  for p in %10 %11 %12; do printf 'working on it\n  * Thinking (3s)\n' >"$T/panes/$p"; done
  lease c-001@box1 20
}
seat() { sed -i "s/^$1 .*/$1 $2/" "$T/seats"; }

run() {
  local sn='do_spl_post_renewal_probe'
  case "${PROBE_RED:-}" in
    all) sn='_prp_class() { echo dead; }; do_spl_post_renewal_probe' ;;
    lease) sn='spl_fleet_read() { FH=c-001@box1; FG=7; FA=99999; FW=true; }; do_spl_post_renewal_probe' ;;
    nolock) sn='flock() { return 0; }; do_spl_post_renewal_probe' ;;
    login) sn='_prp_login() { PRP_LOGIN=ok; }; do_spl_post_renewal_probe' ;;
  esac
  SNIPPET="$sn" in_orc SPOOL_ROOT="$T/spool" SPOOL_BOX_ENV="$T/spool/box.env" SPOOL_BOX_TAG=box1 SPOOL_AGENT_USER="$(id -un)" \
    SPOOL_AGENT_ID= MCP_BOT_AGENT_ID= LOGIN_STATE_DIR="$T/state/lc" PROBE_STATE_DIR="$T/state/probe" \
    PROBE_SEATS_CMD="cat '$T/seats'" PROBE_WINDOWS_CMD="cat '$T/windows'" PROBE_DIALOG_SETTLE=0 \
    PROBE_LEASE_CONF="c-001 box1 180" PROBE_LEASE_CMD="$T/bin/lease" PROBE_BOX_EXEC_CMD="$T/bin/bx" PROBE_RESTART_CMD="$T/bin/restart" \
    LOGIN_CAPTURE_CMD="$T/bin/capture" LOGIN_TURN_CMD="$T/bin/turn" LOGIN_KILL_CMD="$T/bin/kill" LOGIN_RESTORE_CMD="$T/bin/restore" \
    LOGIN_AGENT_HOME="$T/home" LOGIN_CRED_CMD="$T/bin/cred" LOGIN_COOLDOWN_MIN=10 LOGIN_ALERT_TO=c-002 LOGIN_FROM=c-001 LOGIN_SEND="$T/bin/send" "$@" 2>&1
}
calls() { grep -E "${1:-.}" "$T/calls" | tr '\n' '|'; }

# 1
reset; out="$(run DRY_RUN=0)"; rc=$?
[[ $rc == 0 && ! -s "$T/calls" && "$out" == *"seats=3 ok=3 login=0 limit=0 dialog=0 nopane=0 dead=0 gone=0"*"restored=0 failed=0 lease=live(c-001@box1,20s)"* ]] \
  && [[ "$(grep -c '^send ' "$T/sends")" == 1 ]] && pass "1 healthy box: nothing restarted, the lease untouched, one report" || { fail "1 healthy rc=$rc"; echo "$out"; cat "$T/calls"; }

# 2
reset; seat c-701 'dead - -'; out="$(run DRY_RUN=0)"
[[ "$(calls)" == "restore c-701 sid=s-c-701 dry=0|" && "$out" == *"dead=1"* && "$out" == *"c-701: dead - restarted: identity_restore resumed its own session"* ]] \
  && pass "2 a dead seat: resumed with its own session, nothing stopped" || { fail "2 dead"; echo "$out"; cat "$T/calls"; }
reset; seat c-701 'off - -'; seat c-702 'off - -'; printf 'c-001@box1\nbox1: c-701@box1 fix\n' >"$T/windows"; out="$(run DRY_RUN=0)"
[[ "$(calls)" == "restore c-701 sid=s-c-701 dry=0|" && "$out" == *"c-702: gone - no process, no window: exited on its own; not restarted"* ]] \
  && pass "2 off with its window open = dead (restored); off with none = gone (left)" || { fail "2 off"; echo "$out"; cat "$T/calls"; }

# 3
reset; printf 'Do you trust the files in this folder?\n ❯ 1. Yes, proceed\n   2. No, exit\n' >"$T/panes/%12"; out="$(run DRY_RUN=0)"
[[ "$(calls)" == "kill pane %12|kill TERM 999999702|restore c-702 sid=s-c-702 dry=0|" && "$out" == *"dialog=1"* ]] \
  && pass "3 a seat parked on a dialog: stopped and resumed with its own session" || { fail "3 dialog"; echo "$out"; cat "$T/calls"; }
reset; printf 'old\nLogin expired · Please run /login\n' >"$T/panes/%11"; echo error >"$T/turn/999999701"; out="$(run DRY_RUN=0)"
[[ "$(calls)" == "kill pane %11|kill TERM 999999701|restore c-701 sid=s-c-701 dry=0|" && "$out" == *"login=1"* ]] \
  && pass "3 a seat on the login screen: stopped and resumed" || { fail "3 login"; echo "$out"; cat "$T/calls"; }

# 4
reset; lease c-001@box1 900; seat c-001 'dead - -'; seat c-702 'dead - -'; out="$(run DRY_RUN=0)"
[[ "$(calls)" == "lease write c-001@box1 7 failover|restore c-001 sid=s-c-001 dry=0|restore c-702 sid=s-c-702 dry=0|" ]] \
  && [[ "$out" == *"lease=taken(c-001@box1,900s)+kept(same holder)"* ]] \
  && pass "4 orch stale + its seat dead here: lease taken by CAS, the orch seat restarted first" || { fail "4 orch here"; echo "$out"; cat "$T/calls"; }
reset; lease c-001@box2 900; seat c-001 'dead - -'; out="$(run DRY_RUN=0)"
[[ "$(calls)" == "lease write c-001@box1 7 failover|restore c-001 sid=s-c-001 dry=0|boxexec box2|" ]] \
  && [[ "$out" == *"lease=taken(c-001@box2,900s)+kept(remote c-001@box2 still stale)"* ]] \
  && pass "4 orch stale on another box: taken, that box asked through box-exec, not handed back to a still stale holder" || { fail "4 orch remote"; echo "$out"; cat "$T/calls"; }
reset; lease c-701@box1 900; seat c-701 'dead - -'; out="$(run DRY_RUN=0)"
[[ "$(calls)" == "lease write c-001@box1 7 failover|restore c-701 sid=s-c-701 dry=0|lease write c-701@box1 8 handback|" ]] \
  && [[ "$out" == *"lease=taken(c-701@box1,900s)+returned"* ]] \
  && pass "4 a holder on this box, restarted by the run: handed back by CAS" || { fail "4 handback"; echo "$out"; cat "$T/calls"; }
reset; lease c-701@box1 900; seat c-701 'off - -'; printf 'c-001@box1\nc-702@box1\n' >"$T/windows"; out="$(run DRY_RUN=0)"
[[ "$(calls lease)" == "lease write c-001@box1 7 failover|" && "$out" == *"lease=taken(c-701@box1,900s)+kept(c-701@box1 not running here)"* ]] \
  && pass "4 a holder on this box that is gone: the lease kept, not handed to a dead seat" || { fail "4 gone holder"; echo "$out"; cat "$T/calls"; }

# 5
reset; lease c-001@box2 30; seat c-701 'dead - -'; out="$(run DRY_RUN=0)"
[[ "$(calls lease)" == "" && "$out" == *"lease=live(c-001@box2,30s)"* ]] \
  && pass "5 a live orch holder: the lease never written" || { fail "5 live orch"; echo "$out"; cat "$T/calls"; }
reset; lease c-001@box1 900; out="$(run DRY_RUN=0)"
[[ "$(calls lease)" == "" && "$out" == *"lease=kept(c-001@box1 runs here,900s)"* ]] \
  && pass "5 stale on the hub, its seat runs fine here: never written" || { fail "5 runs here"; echo "$out"; cat "$T/calls"; }
reset; lease c-001@box2 900; touch "$T/lease.lose"; out="$(run DRY_RUN=0)"
[[ "$(calls lease)" == "lease write c-001@box1 7 failover|" && "$out" == *"lease=lost(c-001@box2,900s)"* ]] && ! grep -q boxexec "$T/calls" \
  && pass "5 a lost compare-and-set: not taken, no hand-back, no remote ask" || { fail "5 lost"; echo "$out"; cat "$T/calls"; }

# 6: a holder keeps probe.lock until $T/release (a fixture wait)
reset; seat c-701 'dead - -'; mkdir -p "$T/state/probe"; touch "$T/state/probe/probe.lock"
flock -x "$T/state/probe/probe.lock" -c "touch '$T/locked'; i=0; while [ ! -f '$T/release' ] && [ \$i -lt 300 ]; do sleep 0.1; i=\$((i + 1)); done" &
hp=$!
wait_event 30 test -f "$T/locked"
out="$(run DRY_RUN=0)"; rc=$?
touch "$T/release"; wait "$hp"; rm -f "$T/locked" "$T/release"
[[ $rc == 0 && ! -s "$T/calls" && "$out" == *"another probe holds"*"skipped, nothing restarted"* ]] \
  && pass "6 two probes: the second skips, nothing restarted" || { fail "6 lock rc=$rc"; echo "$out"; cat "$T/calls"; }

# 7
reset; seat c-701 'dead - -'; out="$(run DRY_RUN=0 PROBE_VIA=claude PROBE_CLAUDE_CMD="$T/bin/claude-dead")"
[[ "$(calls)" == "restore c-701 sid=s-c-701 dry=0|" && "$out" == *"the probe claude did not finish (exit 127"*"the shell probe runs instead"* ]] \
  && pass "7 the probe claude cannot start: the shell probe runs" || { fail "7 fallback"; echo "$out"; cat "$T/calls"; }
reset; seat c-701 'dead - -'; out="$(run DRY_RUN=0 PROBE_VIA=claude PROBE_CLAUDE_CMD="$T/bin/claude-ok")"
[[ ! -s "$T/calls" && "$out" == *"the probe claude ran it, PROBE-DONE 0"* ]] \
  && pass "7 the probe claude answers PROBE-DONE: no second run" || { fail "7 claude"; echo "$out"; cat "$T/calls"; }

# 8
reset; seat c-701 'dead - -'; run DRY_RUN=0 >/dev/null; : >"$T/calls"; out="$(run DRY_RUN=0)"
[[ ! -s "$T/calls" && "$out" == *"c-701: dead - left alone: restored by this check"* ]] \
  && pass "8 a second run inside the cool-down: nothing restarted" || { fail "8 cool-down"; echo "$out"; cat "$T/calls"; }

# 9
reset; seat c-701 'dead - -'; seat c-702 'dead - -'; mkdir -p "$T/spool/c-701/lifetime"; touch "$T/spool/c-701/lifetime/heldout"
out="$(run DRY_RUN=0 SPOOL_AGENT_ID=c-702)"
[[ ! -s "$T/calls" && "$out" == *"held=1 self=1"* ]] && pass "9 a held-out seat and the caller's own seat: never restarted" || { fail "9 held/self"; echo "$out"; cat "$T/calls"; }

# 10
reset; seat c-701 'dead - -'; rm -f "$T/home/.claude/projects/"*c-701/s-c-701.jsonl; out="$(run DRY_RUN=0 SPOOL_AGENT_ID=c-999 REQ_FROM=c-555)"
[[ "$(calls)" == "restart c-701 dry=0 cause=login-reset req= ev=set|" && "$out" == *"its session cannot resume (its transcript s-c-701 is not in the agent user's home): do_spl_agent_restart started a NEW session"* ]] \
  && pass "10 a session that cannot resume: do_spl_agent_restart CAUSE=login-reset, no requester, said so" || { fail "10 restart"; echo "$out"; cat "$T/calls"; }
grep -qE 'ARS_CAUSES="([^"]* )?login-reset( [^"]*)?"' "$PROJ_ROOT/src/bash/run/spl-agent-restart.func.sh" \
  && pass "10 login-reset is one of do_spl_agent_restart's causes" || fail "10 login-reset not in ARS_CAUSES"

# 11
reset; lease c-001@box2 900; seat c-701 'dead - -'; out="$(run DRY_RUN=1)"
[[ ! -s "$T/calls" && ! -e "$T/sends" && "$out" == *"c-701: dead - PLAN stop"* && "$out" == *"PLAN-take(c-001@box2,900s)"* && "$out" == *"(DRY_RUN)" ]] \
  && pass "11 DRY_RUN=1: plans, touches nothing" || { fail "11 dry"; echo "$out"; cat "$T/calls"; }

# 12: login-check's kick, called on its own
kick() {
  SNIPPET='_lc_deps; LC_DRY=0; LC_STATE="$T_LC"; LC_CRED="cat $T_SHA"; _lc_probe_kick "$V"' in_orc T_LC="$T/state/lc" T_SHA="$T/sha" V="${V:-ok}" \
    AUTH_REPLICA_STATE_DIR="$T/state/ar" LOGIN_PROBE_KICK_CMD="echo kick >>'$T/calls'; echo via=" 2>&1
}
reset; mkdir -p "$T/state/lc" "$T/state/ar"; echo "aaaaaaaaaaaa 1" >"$T/sha"
o1="$(kick)"; o2="$(kick)"; echo "bbbbbbbbbbbb 1" >"$T/sha"; o3="$(kick)"
echo "cccccccccccc 1" >"$T/sha"; echo cccccccccccc >"$T/state/ar/fetched.sha"; o4="$(kick)"
echo "dddddddddddd 1" >"$T/sha"; o5="$(V=expired kick)"
[[ "$o1" == *"first credential seen (aaaaaaaaaaaa), recorded only"* && -z "$o2" && "$o3" == *"PROBE_VIA=claude"* && "$o4" == *"PROBE_VIA=shell"* && -z "$o5" ]] \
  && [[ "$(grep -c kick "$T/calls")" == 2 && "$(cat "$T/state/lc/probe.sha")" == cccccccccccc ]] \
  && pass "12 the kick: first sha recorded, a renewal starts it (claude; shell after the replicator's own), none unchanged or dead" || { fail "12 kick"; printf '%s\n--\n' "$o1" "$o2" "$o3" "$o4" "$o5"; cat "$T/calls"; }

# 13
reset; echo "expired Failed to authenticate" >"$T/login"; lease c-001@box2 900; seat c-701 'dead - -'
printf 'Do you trust the files in this folder?\n ❯ 1. Yes, proceed\n   2. No, exit\n' >"$T/panes/%12"; out="$(run DRY_RUN=0)"
[[ ! -s "$T/calls" && "$out" == *"box_login=expired"* && "$out" == *"c-701: dead - left alone: the box login probes 'expired"* && "$out" == *"lease=none"* ]] \
  && grep -q "left alone: the box login" "$T/sends" \
  && pass "13 the box login not ok: nothing stopped or restarted, the lease untouched, said so" || { fail "13 login"; echo "$out"; cat "$T/calls"; }

# 14
reset; printf '● the diff reads: Do you trust the files in this folder?\n  Make auto mode your default permission mode?\n────────────\n❯ \n────────────\n  ⏵⏵ bypass permissions on\n' >"$T/panes/%11"
out="$(run DRY_RUN=0)"
[[ ! -s "$T/calls" && "$out" == *"ok=3"*"dialog=0"* ]] && pass "14 dialog words in the transcript above the idle prompt: ok, not stopped" || { fail "14 transcript"; echo "$out"; cat "$T/calls"; }
reset; printf 'done\n Make auto mode your default permission mode?\n ❯ 1. Yes, set auto mode as my default\n   2. No, keep bypass permissions\n' >"$T/panes/%11"
out="$(run DRY_RUN=0)"
[[ "$(calls)" == "kill pane %11|kill TERM 999999701|restore c-701 sid=s-c-701 dry=0|" && "$out" == *"dialog=1"* ]] \
  && pass "14 the auto-mode offer below the prompt: dialog, stopped and resumed" || { fail "14 offer"; echo "$out"; cat "$T/calls"; }

# 15
reset; out="$(run DRY_RUN=0 PROBE_VIA=claude PROBE_CLAUDE_CMD="$T/bin/claude-env")"
grep -q "SPOOL_ROOT=$T/spool SPOOL_TMUX_SOCKET=[^ ]* LOGIN_STATE_DIR=$T/state/lc PROBE_STATE_DIR=$T/state/probe PROBE_VIA=shell DRY_RUN=0 ./run" "$T/prompt" \
  && pass "15 the probe claude's command names SPOOL_ROOT and the state dirs" || { fail "15 env"; cat "$T/prompt"; }
# a setsid stub on PATH: a broken guard logs, never starts a live probe
mkdir -p "$T/stub"; printf '#!/bin/sh\necho "setsid $*" >>"%s/calls"\n' "$T" >"$T/stub/setsid"; chmod +x "$T/stub/setsid"
reset; mkdir -p "$T/state/lc"; echo aaaaaaaaaaaa >"$T/state/lc/probe.sha"; echo "bbbbbbbbbbbb 1" >"$T/sha"
out="$(SNIPPET='_lc_deps; LC_DRY=0; LC_STATE="$T_LC"; LC_CRED="cat $T_SHA"; _lc_probe_kick ok' in_orc T_LC="$T/state/lc" T_SHA="$T/sha" \
  AUTH_REPLICA_STATE_DIR="$T/state/ar" LOGIN_PROBE_KICK_CMD= 2>&1)"
[[ "$out" == *"NOT started: SPOOL_TEST=1"* && ! -s "$T/calls" ]] \
  && pass "15 under SPOOL_TEST with no stub the kick starts no real probe" || { fail "15 kick guard"; echo "$out"; }

# 16
reset; seat c-701 'dead - -'; mkdir -p "$T/state/lc"
out="$(exec 9>>"$T/state/lc/tick.lock"; flock 9; run DRY_RUN=0 PROBE_LOCK_WAIT=1 9>&-)"; rc=$?
[[ $rc == 75 && ! -s "$T/calls" && "$out" == *"tick.lock still held after 1s - NOT done"* ]] \
  && pass "16 the tick lock held: exit 75, NOT done, nothing restarted" || { fail "16 tick lock rc=$rc"; echo "$out"; cat "$T/calls"; }
out="$(run DRY_RUN=0 PROBE_VIA=claude PROBE_CLAUDE_CMD="echo PROBE-DONE 75; :")"; rc=$?
[[ $rc == 75 && ! -s "$T/calls" && "$out" == *"NOT done"* && "$out" != *"ran it"* ]] \
  && pass "16 the claude's PROBE-DONE 75: NOT done, never said as run" || { fail "16 claude 75 rc=$rc"; echo "$out"; }

# 17: the seats' records name panes of a scratch tmux server, their claudes are
# processes of a fixture /proc; only the box config names the socket
sk="$T/tm/s.sock"; mkdir -p "$T/tm"; printf 'SPOOL_TMUX_SOCKET=%s\n' "$sk" >"$T/box17.env"
tm() { env -u TMUX tmux -f /dev/null -S "$sk" "$@"; }
trap 'tm kill-server 2>/dev/null; rm -rf "$T"' EXIT
printf '#!/bin/sh\necho "restore-sock ${SPOOL_TMUX_SOCKET:-none}" >>"%s/calls"\nexec "%s/bin/restore"\n' "$T" "$T" >"$T/bin/restore17"; chmod +x "$T/bin/restore17"
r17() { run PROBE_SEATS_CMD= PROBE_WINDOWS_CMD= TMUX= SPOOL_TMUX_SOCKET= SPOOL_BOX_ENV="$T/box17.env" AI_PROC_ROOT="$T/proc" LOGIN_RESTORE_CMD="$T/bin/restore17" DRY_RUN=0 "$@"; }
rec17() {  # ID PANE: alive in PANE, as the identity map writes it
  local pid="999999${1#c-}" pr; pr="$T/proc/$pid"; mkdir -p "$pr"
  printf '%s (claude) S%s 4242 0\n' "$pid" "$(printf ' 0%.0s' {1..18})" >"$pr/stat"
  printf 'claude\0' >"$pr/cmdline"; echo claude >"$pr/comm"; printf 'SPOOL_AGENT_ID=%s\0' "$1" >"$pr/environ"
  sed -i "s/^ \"kind\"/ \"alive\": true,\n \"pid\": $pid,\n \"proc_start\": 4242,\n \"pane_id\": \"$2\",\n \"kind\"/" "$T/spool/agents/$1.json"
}
reset17() { reset; rm -f "$T/spool/agents/c-001.json"; lease c-001@box2 900; rec17 c-701 %0; rec17 c-702 "${1:-%1}"; }
blind17() {  # LABEL: $out, $rc of a run that could read no pane
  [[ $rc == 76 && ! -s "$T/calls" && "$out" == *"NOT done, it could not see the terminals on $sk "*"while 2 seat(s) are alive: nothing stopped or restarted"* ]] \
    && grep -q 'could not see the terminals' "$T/sends" \
    && pass "17 $1 with live seats: exit 76, nothing stopped, the lease untouched, said so" || { fail "17 $1 rc=$rc"; echo "$out"; cat "$T/calls"; }
}
tm new-session -d -s s17 'exec sleep 600' \; new-window -d 'exec sleep 600'
reset17; lease c-001@box2 20; out="$(r17)"; rc=$?
[[ $rc == 0 && ! -s "$T/calls" && "$out" == *"seats=2 ok=2 "*"nopane=0 "*"stopped=0 "* ]] \
  && pass "17 no TMUX, no SPOOL_TMUX_SOCKET: the box config's socket, live seats ok, nothing stopped" || { fail "17 socket rc=$rc"; echo "$out"; cat "$T/calls"; }
reset17 %99; lease c-001@box2 20; out="$(r17)"
[[ "$(calls)" == "kill pane -|kill TERM 999999702|restore-sock $sk|restore c-702 sid=s-c-702 dry=0|" && "$out" == *"ok=1 "*"nopane=1 "*"stopped=1 restored=1"* ]] \
  && pass "17 a live seat with no pane beside one that has one: stopped and resumed, on the same socket" || { fail "17 nopane"; echo "$out"; cat "$T/calls"; }
reset17; out="$(r17 PROBE_VIA=claude PROBE_CLAUDE_CMD="$T/bin/claude-env")"
grep -qF "SPOOL_TMUX_SOCKET=$sk " "$T/prompt" && pass "17 the probe claude's command names the box's socket" || { fail "17 prompt"; cat "$T/prompt"; }
out="$(r17 PROBE_VIA=claude PROBE_CLAUDE_CMD="echo PROBE-DONE 76; :")"; rc=$?
[[ $rc == 76 && "$out" == *"NOT done"* && "$out" != *"ran it"* ]] && pass "17 the claude's PROBE-DONE 76: NOT done, never said as run" || { fail "17 claude 76 rc=$rc"; echo "$out"; }
tm set -s exit-empty off \; kill-session -t s17; reset17; out="$(r17)"; rc=$?; blind17 "a server with 0 panes"
tm kill-server; reset17; out="$(r17)"; rc=$?; blind17 "no server on the socket"
reset17; lease c-001@box2 20; rm -rf "$T/proc"; out="$(r17)"; rc=$?
[[ $rc == 0 && "$(calls '^restore c')" == "restore c-701 sid=s-c-701 dry=0|restore c-702 sid=s-c-702 dry=0|" ]] \
  && pass "17 no server and no live seat: the dead seats are resumed as before" || { fail "17 all dead rc=$rc"; echo "$out"; cat "$T/calls"; }

# 18: SPL-9360 the probe claude in ONE named window of the box's tmux server
# (a scratch one), never detached. The stub claude is found the way the real
# one is: through the login shell of the HOME the window runs with.
sk18="$T/tm/s18.sock"; h18="$T/h18"; mkdir -p "$h18/bin"; printf 'SPOOL_TMUX_SOCKET=%s\n' "$sk18" >"$T/box18.env"
cat >"$h18/bin/claude" <<STUB
#!/bin/bash
w=none; [[ -n "\${TMUX_PANE:-}" ]] && w="\$(tmux display-message -p -t "\$TMUX_PANE" '#{window_name}')"
echo "claude window=\$w" >>"$T/calls18"
[[ -e "$h18/slow" ]] && exec sleep 30
echo "PROBE-DONE 0"
STUB
chmod +x "$h18/bin/claude"; printf 'PATH="%s/bin:$PATH"\n' "$h18" >"$h18/.profile"
tm18() { env -u TMUX HOME="$h18" tmux -f /dev/null -S "$sk18" "$@"; }
trap 'tm kill-server 2>/dev/null; tm18 kill-server 2>/dev/null; rm -rf "$T"' EXIT
r18() { r17 SPOOL_BOX_ENV="$T/box18.env" HOME="$h18" "$@"; }
wins18() { tm18 list-windows -a -F '#{window_name}' 2>/dev/null | tr '\n' '|'; }
tm18 new-session -d -s s18 'exec sleep 600' \; new-window -d 'exec sleep 600'
reset17; lease c-001@box2 20; rm -f "$T/calls18"; out="$(r18 PROBE_VIA=claude PROBE_CLAUDE_CMD=)"; rc=$?
[[ $rc == 0 && "$(cat "$T/calls18" 2>/dev/null)" == "claude window=renewal-probe@box1" && "$out" == *"runs in tmux window 'renewal-probe@box1'"*"the probe claude ran it, PROBE-DONE 0"* ]] \
  && [[ "$(wins18)" != *renewal-probe* && ! -s "$T/calls" ]] \
  && pass "18 the probe claude runs in its own tmux window 'renewal-probe@box1', which closes when it ends" || { fail "18 window rc=$rc"; echo "$out"; cat "$T/calls18" 2>/dev/null; wins18; }
reset17; lease c-001@box2 20; rm -f "$T/calls18"; touch "$h18/slow"; out="$(r18 PROBE_VIA=claude PROBE_CLAUDE_CMD= PROBE_CLAUDE_TIMEOUT=1)"; rc=$?; rm -f "$h18/slow"
[[ $rc == 0 && "$(cat "$T/calls18" 2>/dev/null)" == "claude window=renewal-probe@box1" && "$out" == *"did not finish (exit 124"*"seats=2 ok=2 "* ]] \
  && [[ "$(wins18)" != *renewal-probe* ]] && grep -q 'did not finish (exit 124' "$T/sends" \
  && pass "18 a probe claude past its time cap: its window closed, the shell probe ran, the report says why" || { fail "18 cap rc=$rc"; echo "$out"; wins18; }
tm18 new-window -d -n renewal-probe@box1 'exec sleep 600'; reset17; lease c-001@box2 20; out="$(r18)"; rc=$?
[[ $rc == 0 && ! -s "$T/calls" && "$out" == *"seats=2 ok=2 "*"stopped=0 "* && "$(wins18)" == *renewal-probe@box1* ]] \
  && pass "18 the probe's own window is no seat: not counted, never stopped" || { fail "18 own window rc=$rc"; echo "$out"; wins18; }
tm18 kill-server; reset17; rm -f "$T/calls18"; out="$(r18 PROBE_VIA=claude PROBE_CLAUDE_CMD=)"; rc=$?
[[ $rc == 76 && ! -e "$T/calls18" && "$out" == *"no claude started: no tmux session on socket $sk18"*"the shell probe runs instead"* ]] && grep -q 'no claude started: no tmux session' "$T/sends" \
  && pass "18 no tmux server: no claude started, the shell probe ran, the report says why" || { fail "18 no server rc=$rc"; echo "$out"; cat "$T/calls18" 2>/dev/null; }

echo "=== spl-post-renewal-probe${PROBE_RED:+ (RED control $PROBE_RED)}: $fails failure(s) ==="
((fails == 0))
