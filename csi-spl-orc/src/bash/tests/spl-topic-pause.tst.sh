#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spec 179 3.2 Door B layer B2 (SPL-6849) - do_spl_topic_pause relays
#          a person's pause or resume through the desk's `spool topic-pause`,
#          and spl_topic_paused reads a topic's pause (`spool lane --paused
#          --topic`). The desk spool is stubbed: every call is logged (args
#          joined by "|"); `topic-pause` fails with PAUSE_ERR on stderr when it
#          is set, else prints the hub's answer.
#   1. the dry run (default) sends nothing
#   2. DRY_RUN=0: one topic-pause with --task, --as, --cause; the JSON line
#      carries env, tenant, agent, op and the hub's answer
#   3. TOPIC_PAUSE_OP=resume adds --resume
#   4. a bad topic id, no cause msg id, a bad op: FATAL before any spool call
#   5. the hub's not_allowed: exit 1, the FATAL names the 3.1 policy
#   6. spl_topic_paused: paused -> 0 "<by> <at>"; live -> 1; no answer -> 2;
#      SPOOL_TEST=1 with no TOPIC_PAUSED_CMD nor LANE_HUB_CMD -> 2; the real read is
#      `lane --fleet <fleet> --paused --topic <t>` on the lane map's desk
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
export IN_ORC_RUN="spl-topic-pause spl-lane-map spl-desk-up"

orc_stub 1 gcloud curl docker cloud-sql-proxy spool tmux
TOPIC=55555555-5555-4555-8555-555555555555
CAUSE=66666666-6666-4666-8666-666666666666
mkdir -p "$T/state/dev/desk/t1/box-desk/spool/c-002"
echo pub >"$T/state/dev/desk/t1/box-desk/pinned"

# relay [VAR=value]... - do_spl_topic_pause against the stubbed spool; calls
# in $T/calls, the output in $T/o, the exit code in $T/rc.
relay() {
  : >"$T/calls"
  SNIPPET='do_spl_desk_cnf() { SPL_HUB_URL=https://hub.invalid; }
spl_host_spool() { :; }
spl_desk_spool() {
  while [[ $# -gt 0 && "$1" != -- ]]; do shift; done; shift
  local IFS="|"; echo "$*" >>"$CALLS"
  [[ -n "${PAUSE_ERR:-}" ]] && { echo "spool: $PAUSE_ERR" >&2; return 1; }
  echo "{\"task_id\":\"'"$TOPIC"'\",\"paused\":true,\"paused_by\":\"HUM-10\"}"
}
do_spl_topic_pause' in_orc TENANT_ID=t1 DESK_BOX=box-desk DESK_AGENT=c-002 TOPIC_ID="$TOPIC" PAUSE_CAUSE_MSG="$CAUSE" \
    CALLS="$T/calls" "$@" >"$T/o" 2>&1
  echo $? >"$T/rc"
}
calls() { grep -c '^topic-pause|' "$T/calls"; }

# --- 1. dry run ---------------------------------------------------------------
relay
[[ "$(cat "$T/rc")" == 0 && "$(calls)" == 0 ]] && grep -q "DRY_RUN would: pause the agents of topic $TOPIC as c-002" "$T/o" &&
  pass "1. the dry run sends nothing" || fail "1. rc=$(cat "$T/rc") calls=$(cat "$T/calls") out=$(cat "$T/o")"

# --- 2. pause -----------------------------------------------------------------
relay DRY_RUN=0
line="$(grep '^{' "$T/o")"
[[ "$(cat "$T/rc")" == 0 && "$(cat "$T/calls")" == "topic-pause|--task|$TOPIC|--as|c-002|--cause|$CAUSE" ]] &&
  [[ "$(jq -r '"\(.env) \(.tenant) \(.agent) \(.op) \(.pause.paused) \(.pause.paused_by)"' <<<"$line")" == "dev t1 c-002 pause true HUM-10" ]] &&
  pass "2. one topic-pause with --task, --as and --cause; the JSON line carries the hub's answer" ||
  fail "2. rc=$(cat "$T/rc") calls=$(cat "$T/calls") out=$(cat "$T/o")"

# --- 3. resume ----------------------------------------------------------------
relay DRY_RUN=0 TOPIC_PAUSE_OP=resume
[[ "$(cat "$T/rc")" == 0 && "$(cat "$T/calls")" == "topic-pause|--task|$TOPIC|--as|c-002|--cause|$CAUSE|--resume" ]] &&
  grep -q '"op":"resume"' "$T/o" && pass "3. TOPIC_PAUSE_OP=resume adds --resume" ||
  fail "3. rc=$(cat "$T/rc") calls=$(cat "$T/calls") out=$(cat "$T/o")"

# --- 4. refusals before any call ----------------------------------------------
for bad in "TOPIC_ID=55555555" "TOPIC_ID=${TOPIC}0" "PAUSE_CAUSE_MSG=" "PAUSE_CAUSE_MSG=m-1" "TOPIC_PAUSE_OP=stop"; do
  relay DRY_RUN=0 "$bad"
  [[ "$(cat "$T/rc")" == 1 && "$(calls)" == 0 ]] && grep -q FATAL "$T/o" &&
    pass "4. $bad: FATAL before any spool call" || fail "4. $bad rc=$(cat "$T/rc") calls=$(cat "$T/calls") out=$(cat "$T/o")"
done

# --- 5. the hub refuses -------------------------------------------------------
relay DRY_RUN=0 PAUSE_ERR="hub refused: not_allowed (this workspace does not let HUM-3 pause or resume this topic's agents)"
[[ "$(cat "$T/rc")" == 1 && "$(calls)" == 1 ]] && grep -q 'Who can archive topics", spec 179 3.1' "$T/o" &&
  pass "5. not_allowed: exit 1, the FATAL names the 3.1 policy" || fail "5. rc=$(cat "$T/rc") out=$(cat "$T/o")"

# --- 6. spl_topic_paused ------------------------------------------------------
cat >"$T/answer.sh" <<'EOS'
#!/bin/sh
echo "$*" >>"$PROBE_LOG"
case "$ANSWER" in
  paused) echo '{"fleet":"main","lanes":[],"topic":"t","topic_paused_at":"2026-11-30T04:00:00Z","topic_paused_by":"HUM-10"}' ;;
  live) echo '{"fleet":"main","lanes":[],"topic":"t"}' ;;
  *) echo "spool: dial hub: connection refused"; exit 1 ;;
esac
EOS
chmod +x "$T/answer.sh"
probe() { # <answer> [VAR=value]... -> "<rc> <stdout>"
  local a="$1"; shift
  : >"$T/probe.log"
  SNIPPET='out="$(spl_topic_paused "$TOPIC")"; echo "$? $out"' in_orc ANSWER="$a" TOPIC="$TOPIC" PROBE_LOG="$T/probe.log" "$@" 2>/dev/null | tail -1
}
[[ "$(probe paused TOPIC_PAUSED_CMD="$T/answer.sh")" == "0 HUM-10 2026-11-30T04:00:00Z" ]] &&
  [[ "$(probe live TOPIC_PAUSED_CMD="$T/answer.sh")" == "1 " && "$(probe down TOPIC_PAUSED_CMD="$T/answer.sh")" == "2 " ]] &&
  pass "6. paused -> 0 with who and since; live -> 1; no answer -> 2" ||
  fail "6. paused='$(probe paused TOPIC_PAUSED_CMD="$T/answer.sh")' live='$(probe live TOPIC_PAUSED_CMD="$T/answer.sh")' down='$(probe down TOPIC_PAUSED_CMD="$T/answer.sh")'"
[[ "$(probe paused SPOOL_TEST=1)" == "2 " ]] && pass "6. SPOOL_TEST=1 with no TOPIC_PAUSED_CMD reads no hub: 2" || fail "6. SPOOL_TEST: $(probe paused SPOOL_TEST=1)"
mkdir -p "$T/spool/dispatch"
r="$(probe paused SPOOL_ROOT="$T/spool" LANE_FLEET=main LANE_BOX=box-desk LANE_HUB_CMD="$T/answer.sh")"
[[ "$r" == "0 HUM-10 2026-11-30T04:00:00Z" && "$(cat "$T/probe.log")" == "lane --fleet main --paused --topic $TOPIC" ]] &&
  pass "6. the real read is lane --fleet main --paused --topic <t> on the lane map's desk" || fail "6. lane read: '$r' $(cat "$T/probe.log")"
r="$(probe paused SPOOL_ROOT="$T/spool" LANE_FLEET= LEASE_FLEET= LANE_HUB_CMD="$T/answer.sh")"
[[ "$r" == "2 " && ! -s "$T/probe.log" ]] && pass "6. no fleet (one machine, no lane map): 2, no read" || fail "6. no fleet: '$r' $(cat "$T/probe.log")"

echo
if (( fails > 0 )); then echo "FAILED: $fails"; exit 1; fi
echo "ALL PASSED"
