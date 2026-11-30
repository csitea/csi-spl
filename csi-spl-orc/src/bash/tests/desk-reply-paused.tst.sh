#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spec 179 5.2 row 2 (SPL-6849) - do_spl_desk_reply into a paused
#          topic. The hub's onSend refuses an agent's post a person would read
#          there (409 topic_paused, row 1; a DM with --ref to it too); the
#          action turns that into exit 10 with nothing sent, and never falls
#          back to a DM (spec 067 edge 2). The desk spool is stubbed: `send`
#          fails with SEND_ERR on stderr (the hub's refusal as the spool CLI
#          prints it), only for a send whose args hold SEND_ERR_TASK when set;
#          `hub-tail` fails with TAIL_FAIL=1; every call is logged.
#   1. a reply in the paused topic: exit 10, the FATAL names the pause, one send
#   2. a DM about the paused topic (spec 067): refused in the topic, exit 10,
#      no DM fallback (one send, no edge 2 WARN)
#   3. a box that cannot read the topic answers in the DM with --ref T: the
#      hub refuses that too, exit 10
#   4. CONTROL: another error in the topic still falls back to the DM (two
#      sends, the second --ref T), exit 0
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0

orc_stub 1 gcloud curl docker cloud-sql-proxy spool tmux
DM=44444444-4444-4444-8444-444444444444
TOPIC=55555555-5555-4555-8555-555555555555
PAUSED="hub refused: topic_paused (topic $TOPIC is paused by HUM-10 since 2026-11-30T04:00:00Z: agents do not post in it until it is resumed; nothing was sent)"
mkdir -p "$T/state/dev/desk/t1/box-desk/spool/c-002"
echo pub >"$T/state/dev/desk/t1/box-desk/pinned"
printf 'env: {}\n' >"$T/cnf.yaml"
# a person's DM to the desk about a channel topic (spec 067 ref_task_id)
python3 - "$T/inbox.json" "$DM" "$TOPIC" <<'EOF_PY'
import json, sys
json.dump([{"v": 1, "msg_id": "m-1", "task_id": sys.argv[2], "ts": "2026-11-30T04:05:00Z",
            "from": "HUM-10", "to": "c-002", "kind": "note", "ref_task_id": sys.argv[3],
            "body": "is this deployed?", "files": []}], open(sys.argv[1], "w"))
EOF_PY

# reply [VAR=value]... - DRY_RUN=0 against the stubbed spool; calls in
# $T/calls (args joined by "|"), the output in $T/o, the exit code in $T/rc.
reply() {
  : >"$T/calls"
  rm -f "$T/state/dev/desk/t1/box-desk/answered"
  SNIPPET='do_spl_desk_cnf() { SPL_HUB_URL=https://hub.invalid; SPL_CNF="$CNF"; }
spl_host_spool() { :; }
spl_desk_spool() {
  while [[ $# -gt 0 && "$1" != -- ]]; do shift; done; shift
  local IFS="|"; echo "$*" >>"$CALLS"
  case "$1" in
    recv) cat "$INBOX" ;;
    topics) return 1 ;;
    hub-tail) [[ "${TAIL_FAIL:-0}" == 1 ]] && return 1; echo "{\"msg_id\":\"r-1\"}" ;;
    send) if [[ -n "${SEND_ERR:-}" && ( -z "${SEND_ERR_TASK:-}" || "$*" == *"$SEND_ERR_TASK"* ) ]]; then
        echo "spool: $SEND_ERR" >&2; return 1
      fi
      echo "{\"msg_id\":\"s-1\",\"delivery\":\"sent\"}" ;;
  esac
}
do_spl_desk_reply' in_orc TENANT_ID=t1 DESK_BOX=box-desk DESK_AGENT=c-002 DESK_BODY="Dev and prd serve 1.4.2." DRY_RUN=0 \
    CALLS="$T/calls" INBOX="$T/inbox.json" CNF="$T/cnf.yaml" "$@" >"$T/o" 2>&1
  echo $? >"$T/rc"
}
sends() { grep -c '^send|' "$T/calls"; }

# --- 1. a reply in the paused topic --------------------------------------------------
reply DESK_TO=HUM-10 DESK_TASK="$TOPIC" SEND_ERR="$PAUSED"
[[ "$(cat "$T/rc")" == 10 && "$(sends)" == 1 ]] && grep -q "FATAL nothing was sent: topic $TOPIC is paused (spec 179)" "$T/o" &&
  pass "1. a reply in a paused topic: exit 10, the FATAL names the pause, one send" ||
  fail "1. rc=$(cat "$T/rc") sends=$(sends) out=$(cat "$T/o")"

# --- 2. a DM about the paused topic: no DM fallback ----------------------------------
reply SEND_ERR="$PAUSED"
[[ "$(cat "$T/rc")" == 10 && "$(sends)" == 1 ]] && grep -q -- "--task|$TOPIC|" "$T/calls" && ! grep -q 'spec 067 edge 2' "$T/o" &&
  ! grep -q -- "--ref|$TOPIC" "$T/calls" && grep -q "topic $TOPIC is paused" "$T/o" &&
  pass "2. a DM about a paused topic is refused in the topic and not sent as a DM (one send, exit 10)" ||
  fail "2. rc=$(cat "$T/rc") calls=$(cat "$T/calls") out=$(cat "$T/o")"

# --- 3. a box that cannot read the topic: the DM with --ref is refused too -----------
reply SEND_ERR="$PAUSED" TAIL_FAIL=1
[[ "$(cat "$T/rc")" == 10 && "$(sends)" == 1 ]] && grep -q -- "--ref|$TOPIC" "$T/calls" && grep -q "topic $TOPIC is paused" "$T/o" &&
  pass "3. the DM with --ref to a paused topic is refused by the hub: exit 10" ||
  fail "3. rc=$(cat "$T/rc") calls=$(cat "$T/calls") out=$(cat "$T/o")"

# --- 4. CONTROL: another error in the topic still falls back ---------------------------
reply SEND_ERR="hub refused: unpinned_box" SEND_ERR_TASK="--task|$TOPIC|"
[[ "$(cat "$T/rc")" == 0 && "$(sends)" == 2 ]] && grep -q -- "--ref|$TOPIC" "$T/calls" && grep -q 'spec 067 edge 2' "$T/o" &&
  pass "4. CONTROL: another refusal in the topic falls back to the DM with --ref (two sends, exit 0)" ||
  fail "4. rc=$(cat "$T/rc") calls=$(cat "$T/calls") out=$(cat "$T/o")"

echo
if (( fails > 0 )); then echo "FAILED: $fails"; exit 1; fi
echo "ALL PASSED"
