#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spl-orch-watch (SPL-8046, spec 060 orch-watch.md) says whether an
# orchestrator runs and which box would take over, and acts on nothing.
#   1..4  do_build_spl_orch_watch and orch-watch-cron.sh, with stubs: dry run by
#         default, a wrong version refused, the order written, no binary = rc 3
# With the real binary against a stub spool, a fake /proc and a fake checkout:
#   5     a live session on the holder: running, elects nobody
#   6     the 2026-12-14 probe: an agy that inherited SPOOL_AGENT_ID is no
#         orchestrator. RED CONTROL beside it: the lease's own pid test
#         (spl_lease_agent_pid) does take that process for the seat
#   7     the order is kept, and a box with no beats is skipped
#   8     a lease renewed while the seat's own heartbeat is stale: not running
#   9     an ask nobody acked: not answering; a held ask: running
#   10    sniff mode: no hub write, no post, no state file
#   11    alert mode: one post per episode, by the elected box only, again
#         after a recovery
#   12    write_beat: one compare-and-set of beat-orch-<box>, never of orch
#   13    a hub that hangs or answers rubbish: unknown, rc 1, inside run_max_s
# The binary: SPL_ORCH_WATCH_TEST_BIN, else <checkout>/bin/spl-orch-watch of the
# crate's version; with neither 5..13 are SKIPPED (CI builds it and sets
# SPL_ORCH_WATCH_TEST_REQUIRE=1, which turns the skip into a failure).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
want_ver=$(sed -n 's/^version = "\(.*\)"$/\1/p' "$PROJ_ROOT/src/rust/spl-orch-watch/Cargo.toml" | sed -n 1p)

# 1..3: the build action, in a subshell (it sources the action)
(
  fails=0
  do_log() { echo "$*"; }
  # shellcheck source=../run/build-spl-orch-watch.func.sh
  . "$PROJ_ROOT/src/bash/run/build-spl-orch-watch.func.sh"
  # shellcheck disable=SC2034 # the sourced action reads them
  PROJ_PATH="$PROJ_ROOT" APP_PATH="$T/act" SPOOL_ROOT="$T/act-spool"
  mkdir -p "$SPOOL_ROOT/dispatch"
  for v in "$want_ver" 9.9.9; do printf '#!/bin/sh\necho "spl-orch-watch %s"\n' "$v" >"$T/bin-$v"; chmod +x "$T/bin-$v"; done
  out=$(SPL_ORCH_WATCH_BIN="$T/bin-$want_ver" ORCH_WATCH_ORDER=b,a do_build_spl_orch_watch)
  [[ "$out" == *"DRY RUN"* && ! -e "$APP_PATH/bin" && ! -e "$SPOOL_ROOT/dispatch/orch-watch.conf" ]] &&
    pass "1. dry run by default: a plan, nothing written" || fail "1. dry run: $out"
  out=$(DRY_RUN=0 SPL_ORCH_WATCH_BIN="$T/bin-9.9.9" do_build_spl_orch_watch); rc=$?
  [[ $rc -ne 0 && ! -e "$APP_PATH/bin/spl-orch-watch" ]] && pass "2. a wrong version is refused" || fail "2. rc $rc: $out"
  out=$(DRY_RUN=0 SPL_ORCH_WATCH_BIN="$T/bin-$want_ver" ORCH_WATCH_ORDER=b,a do_build_spl_orch_watch); rc=$?
  [[ $rc -eq 0 && -x "$APP_PATH/bin/spl-orch-watch" && "$(cat "$SPOOL_ROOT/dispatch/orch-watch.conf")" == ORCH_WATCH_ORDER=b,a ]] &&
    pass "3. DRY_RUN=0 installs the binary and writes the order" || fail "3. rc $rc: $out"
  exit "$fails"
)
fails=$((fails + $?))

CO="$T/co"
mkdir -p "$CO/bin" "$CO/csi-spl-orc/src/bash/scripts" "$CO/csi-spl-cnf/csi-spl"
cp "$PROJ_ROOT/src/bash/scripts/orch-watch-cron.sh" "$CO/csi-spl-orc/src/bash/scripts/"
out=$(bash "$CO/csi-spl-orc/src/bash/scripts/orch-watch-cron.sh"); rc=$?
[[ $rc -eq 3 && "$out" == *"FATAL no $CO/bin/spl-orch-watch"* ]] && pass "4. no binary: rc 3 and one line" || fail "4. rc $rc: $out"

BIN="${SPL_ORCH_WATCH_TEST_BIN:-$APP_ROOT/bin/spl-orch-watch}"
if [[ "$("$BIN" --version 2>/dev/null)" != "spl-orch-watch $want_ver" ]]; then
  if [[ "${SPL_ORCH_WATCH_TEST_REQUIRE:-0}" == 1 ]]; then fail "5..13: no spl-orch-watch $want_ver at $BIN"
  else echo "SKIP: the spl-orch-watch cases 5..13: no SPL_ORCH_WATCH_TEST_BIN and no $APP_ROOT/bin/spl-orch-watch $want_ver (build: cd csi-spl-orc && ./run -a do_build_spl_orch_watch)"; fi
  [[ "$fails" -eq 0 ]]; exit
fi
cp "$BIN" "$CO/bin/spl-orch-watch"

export HOME="$T/home" SPOOL_ROOT="$T/spool" ORCH_WATCH_PROC="$T/proc" H="$T/hub"
# a hung hub answers after HANG_S; case 13 proves the run was cut well before it
export HANG_S=60
CLOUD="$HOME/.local/share/csi-spl/cloud/prd"
mkdir -p "$CLOUD/bin" "$SPOOL_ROOT/dispatch" "$H"
# the stub hub: one file per lease role ("<holder> <gen> <age>"), every call logged
cat >"$CLOUD/bin/spool" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$H/calls"
[[ -e "$H/hang" ]] && exec sleep "$HANG_S"
[[ -e "$H/rubbish" ]] && { echo "FATAL no desk"; exit 0; }
case "$1" in
  lease)
    role=""; holder=""; gen=""
    while [[ $# -gt 0 ]]; do case "$1" in --role) role="$2" ;; --holder) holder="$2" ;; --if-gen) gen="$2" ;; esac; shift; done
    [[ -z "$holder" ]] || echo "$holder $((gen + 1)) 0" >"$H/$role"
    h="" g=0 a=-1; [[ -s "$H/$role" ]] && read -r h g a <"$H/$role"
    printf '{"holder":"%s","gen":%s,"age_s":%s,"won":true}\n' "$h" "$g" "$a" ;;
  box-beat) now=$(date -u +%Y-%m-%dT%H:%M:%SZ); sep=""; printf '{"rows":['
    while read -r b; do printf '%s{"box":"%s","beat_at":"%s"}' "$sep" "$b" "$now"; sep=,; done <"$H/up"; echo ']}' ;;
  ask) cat "$H/asks" ;;
esac
STUB
cat >"$CO/csi-spl-orc/run" <<'STUB'
#!/usr/bin/env bash
echo "$* $DESK_CHANNEL ${DESK_ALERT_KIND:-none} $DRY_RUN $DESK_BODY" >>"$H/posts"
STUB
chmod +x "$CLOUD/bin/spool" "$CO/csi-spl-orc/run"

cnf() { # <mode> <write_beat> [run_max_s]
  printf '{"env":{"ORG_APP":"csi-spl","dns":{"api_fqdn":"hub.example.com"},"box":{"orch_watch":{"mode":"%s","write_beat":%s,"beat_max_s":120,"ask_max_s":180,"run_max_s":%s}}}}\n' \
    "$1" "$2" "${3:-150}" >"$CO/csi-spl-cnf/csi-spl/prd.env.json"
}
# this box is b; the orch lease is fresh on <holder>; every box is up; no asks
fixture() { # <holder box>
  rm -rf "$H" "$ORCH_WATCH_PROC" "$SPOOL_ROOT/dispatch/orch-watch.state"; mkdir -p "$H" "$ORCH_WATCH_PROC"
  printf 'LEASE_FLEET=main\nLEASE_ENV=prd\nLEASE_TENANT=t1\nLEASE_MACHINE=b\nLEASE_ORCH=c-001\nLEASE_PRIORITY_ORCH=c,b,a\n' >"$SPOOL_ROOT/dispatch/lease.conf"
  echo ORCH_WATCH_ORDER=a,b,c >"$SPOOL_ROOT/dispatch/orch-watch.conf"
  echo "c-001@$1 5 10" >"$H/orch"; echo "c-001@$1 5 10" >"$H/beat-orch-$1"
  printf 'a\nb\nc\n' >"$H/up"; echo '{"asks":[]}' >"$H/asks"; cnf sniff false
}
proc() { # <pid> <comm> <environ id> <args...>
  local d="$ORCH_WATCH_PROC/$1"; mkdir -p "$d"
  echo "$2" >"$d/comm"; printf 'SPOOL_AGENT_ID=%s\0' "$3" >"$d/environ"; shift 3; printf '%s\0' "$@" >"$d/cmdline"
}
watch() { OUT=$(bash "$CO/csi-spl-orc/src/bash/scripts/orch-watch-cron.sh"); RC=$?; }
is() { # <case> <state> <elected|null>
  local got; got=$(jq -r '"\(.state) \(.would_elect)"' <<<"$OUT" 2>/dev/null)
  [[ "$RC" == 0 && "$got" == "$2 $3" ]] && pass "$1" || fail "$1 (rc $RC, want $2 $3): $OUT"
}

fixture b; proc 70 claude c-001 claude --name c-001@b --resume x
watch; is "5. a live session on the holder: running" running null
fixture b; proc 70 agy c-001 agy; proc 71 claude c-001 claude --name c-0011@b; proc 72 claude c-001 claude --name c-001@a
proc 73 bash c-001 bash claude --name c-001@b # its launcher, which outlives it
watch; is "6. a probe that inherited the seat's id is no orchestrator" not_running a
got=$(SNIPPET='source "$PROJ_PATH/src/bash/run/spl-dispatch-lease.func.sh"; spl_lease_agent_pid c-001' in_orc LEASE_PROC_ROOT="$ORCH_WATCH_PROC" 2>/dev/null)
[[ "$got" == 70 ]] && pass "6. red control: the lease's pid test takes that probe for the seat" || fail "6. red control: spl_lease_agent_pid said '$got', want 70"
fixture a; echo "c-001@a 5 121" >"$H/orch"; watch; is "7. a stale lease: the next box of the order" not_running b
printf 'c\n' >"$H/up"; watch; is "7. a box with no beats is skipped" not_running c
: >"$H/up"; watch; is "7. no box is up: nobody" not_running null
fixture a; watch; is "8. the holder's seat heartbeat is fresh: running" running null
echo "c-001@a 5 300" >"$H/beat-orch-a"; watch; is "8. the lease is renewed, the seat is silent: not running" not_running b
rm "$H/beat-orch-a"; watch; is "8. no heartbeat was ever written: unproven, elects nobody" unproven null
fixture a; echo '{"asks":[{"state":"open","age_s":181}]}' >"$H/asks"; watch; is "9. an ask nobody acked" not_answering b
echo '{"asks":[{"state":"open","acked_by":"c-001@a","age_s":9999},{"state":"acked","acked_by":"c-001@a","age_s":9999}]}' >"$H/asks"
watch; is "9. a held ask is an answer" running null

fixture a; echo "c-001@a 5 999" >"$H/orch"; proc 70 claude c-001 claude --name c-001@b; watch; watch; watch
[[ "$(grep -c . "$H/calls")" -ge 6 ]] && ! grep -q -- --holder "$H/calls" && [[ ! -e "$H/posts" && ! -e "$SPOOL_ROOT/dispatch/orch-watch.state" ]] &&
  pass "10. sniff: no hub write, no post, no state" || fail "10. sniff acted: $(cat "$H/calls" "$H/posts" 2>&1)"
posts() { grep -c '^-a do_spl_desk_post alerts no-orchestrator 0 \*\*ALERT\*\*' "$H/posts" 2>/dev/null; }
cnf alert false; watch; one=$(posts); watch; two=$(posts); watch; watch; four=$(posts)
echo "c-001@a 5 1" >"$H/orch"; watch; echo "c-001@a 5 999" >"$H/orch"; watch; watch; again=$(posts)
[[ "${one:-0} $two $four $again" == "0 1 1 2" ]] && pass "11. alert: one post per episode, on its second run" || fail "11. posts after 1/2/4 runs and a second episode: ${one:-0} $two $four $again"
fixture b; cnf alert false; watch; watch; watch
[[ ! -e "$H/posts" ]] && pass "11. a box that is not the elected one posts nothing" || fail "11. $(cat "$H/posts")"
fixture a; cnf sniff true; watch; none=$(grep -c -- --holder "$H/calls"); proc 70 claude c-001 claude --name c-001@b; watch
[[ "$none" == 0 && "$(grep -- --holder "$H/calls")" == "lease --fleet main --role beat-orch-b --holder c-001@b --if-gen 0" ]] &&
  pass "12. write_beat: one heartbeat row, only while the seat lives" || fail "12. $(grep -- --holder "$H/calls")"
fixture a; touch "$H/rubbish"; watch
[[ $RC == 1 && "$(jq -r .state <<<"$OUT")" == unknown ]] && pass "13. a rubbish answer: unknown, rc 1" || fail "13. rc $RC: $OUT"
fixture a; cnf alert false 2; touch "$H/hang"; t0=$SECONDS; watch
[[ $RC == 1 && "$(jq -r .why <<<"$OUT")" == "cut at run_max_s" && $((SECONDS - t0)) -lt $((HANG_S / 2)) && ! -e "$H/posts" ]] &&
  pass "13. a hung hub: cut at run_max_s, no alert" || fail "13. rc $RC after $((SECONDS - t0))s: $OUT"

[[ "$fails" -eq 0 ]] && { echo "OK spl-orch-watch"; exit 0; }
echo "FAILED spl-orch-watch: $fails"; exit 1
