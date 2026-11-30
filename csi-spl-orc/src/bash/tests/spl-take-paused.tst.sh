#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spec 179 5.2 row 3 (SPL-6849) - no take line in a paused topic.
#          do_spl_take and do_spl_take_auto over a scratch spool root, a fake
#          do_spl_desk_reply (TAKE_REPLY_CMD), a fake topic read
#          (TAKE_POST_CMD), a fake hub tail (TAKE_AUTO_TAIL_CMD) and a fake
#          pause read (TOPIC_PAUSED_CMD: the hub's `lane --paused --topic`
#          answer, paused while $PAUSE_FILE exists). No hub is touched.
#   1. immediate: a paused topic gets TAKE-PAUSED, exit 0, no take line, no
#      take.log row, no TAKE_NOTIFY note
#   2. auto: do_spl_take_auto skips it ("TAKE-AUTO skip <task>: topic paused",
#      one take-auto.log line), no take line
#   3. deferred: a take deferred while the topic was live starts its run
#      (take-defer.pending); the topic is paused before it wakes; the woken
#      run prints TAKE-PAUSED and posts nothing, writes no take.log row
#   4. CONTROL: a live topic, and a pause read with no answer (fail open),
#      each get their one take line
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
# shellcheck source=wait-event.inc.sh
source "$TEST_DIR/wait-event.inc.sh"
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

S="$T/spool"; mkdir -p "$S/dispatch"
printf '# no rows\n' >"$S/channel-rules.tsv"
DESK="$T/state/prd/desk/t1/box-a/spool"; mkdir -p "$DESK"
TOPIC=00000000-0000-4000-8000-0000000000c1
cat >"$T/reply.sh" <<'EOS'
#!/usr/bin/env bash
printf '%s\t%s\t%s\n' "$DESK_AGENT" "$DESK_TASK" "$DESK_BODY" >>"$REPLY_LOG"
EOS
cat >"$T/send.sh" <<'EOS'
#!/usr/bin/env bash
echo "$*" >>"$SEND_LOG"
EOS
cat >"$T/post.sh" <<'EOS'
#!/usr/bin/env bash
cat "$POST_FILE"
EOS
cat >"$T/tail.sh" <<'EOS'
#!/usr/bin/env bash
printf '{"channel":"ops","v":1,"msg_id":"m-1","from":"HUM-10","to":"ALL-0","kind":"note","task_id":"%s","body":"is it red"}\n' "$1"
EOS
# the hub's lane --paused --topic answer: paused while $PAUSE_FILE exists,
# no readable answer while $PAUSE_FILE.bad exists
cat >"$T/paused.sh" <<'EOS'
#!/usr/bin/env bash
[ -e "$PAUSE_FILE.bad" ] && { echo "spool: dial hub: connection refused"; exit 1; }
if [ -e "$PAUSE_FILE" ]; then
  printf '{"fleet":"main","lanes":[],"topic":"%s","topic_paused_at":"2026-11-30T04:00:00Z","topic_paused_by":"HUM-10"}\n' "$1"
else
  printf '{"fleet":"main","lanes":[],"topic":"%s"}\n' "$1"
fi
EOS
# the deferred run's sleep: a slow peer that returns once $GO exists
cat >"$T/nap.sh" <<'EOS'
#!/usr/bin/env bash
while [ ! -e "$GO" ]; do sleep 0.1; done
EOS
# the deferred run's ./run: do_spl_take in the environment it was started with
cat >"$T/run.sh" <<'EOS'
#!/usr/bin/env bash
do_log() { echo "$*" >&2; }
source "$PROJ_PATH/lib/bash/funcs/spl-desk-box.func.sh"
source "$PROJ_PATH/src/bash/run/spl-dispatch-lease.func.sh"
source "$PROJ_PATH/src/bash/run/spl-take.func.sh"
do_spl_take
EOS
chmod +x "$T"/*.sh
export REPLY_LOG="$T/reply.log" SEND_LOG="$T/send.log" POST_FILE="$T/post" PAUSE_FILE="$T/paused" GO="$T/go"
n() { [[ -f "$1" ]] && wc -l <"$1" | tr -d ' ' || echo 0; }
STUBS=(PATH="$PATH" HOME="$HOME" PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$S" SPOOL_TEST=1 REPLY_LOG="$REPLY_LOG" SEND_LOG="$SEND_LOG"
  POST_FILE="$POST_FILE" PAUSE_FILE="$PAUSE_FILE" GO="$GO" TAKE_REPLY_CMD="$T/reply.sh" TAKE_SEND="$T/send.sh"
  TAKE_POST_CMD="$T/post.sh" TOPIC_PAUSED_CMD="$T/paused.sh" TAKE_DEFER_RUN="$T/run.sh" TAKE_DEFER_SLEEP="$T/nap.sh")

# take [VAR=VAL ...]: do_spl_take in a clean shell with the stubs
take() {
  env -i "${STUBS[@]}" ENV=prd TENANT_ID=t1 DESK_AGENT=c-002 DESK_TO=HUM-10 DESK_TASK="$TOPIC" TAKE_BOX=box-a \
    TAKE_PLAN='I read the hub logs' DRY_RUN=0 ACK_DEFER_S=0 "$@" bash -c '
    do_log() { echo "$*" >&2; }
    source "$PROJ_PATH/lib/bash/funcs/spl-desk-box.func.sh"
    source "$PROJ_PATH/src/bash/run/spl-dispatch-lease.func.sh"
    source "$PROJ_PATH/src/bash/run/spl-take.func.sh"
    do_spl_take' 2>&1
}
# auto: do_spl_take_auto in a clean shell with the stubs
auto() {
  env -i "${STUBS[@]}" TAKE_AUTO_TAIL_CMD="$T/tail.sh" TAKE_AUTO_TO=c-002 TAKE_AUTO_FROM=HUM-10 TAKE_AUTO_TASK="$TOPIC" \
    TAKE_AUTO_DESK_ROOT="$DESK" SPOOL_BOX_ID=box-a SPOOL_TENANT=t1 TAKE_AUTO_BODY='is it red' DRY_RUN=0 ACK_DEFER_S=0 bash -c '
    do_log() { echo "$*" >&2; }
    source "$PROJ_PATH/lib/bash/funcs/spl-desk-box.func.sh"
    source "$PROJ_PATH/src/bash/run/spl-dispatch-lease.func.sh"
    source "$PROJ_PATH/src/bash/run/spl-take.func.sh"
    source "$PROJ_PATH/src/bash/run/spl-take-auto.func.sh"
    do_spl_take_auto' 2>&1
}
printf 'TAKE-POST p-1 %s\n' "$(date +%s)" >"$POST_FILE"

# ---- 1. immediate ------------------------------------------------------------
: >"$PAUSE_FILE"
out="$(take TAKE_NOTIFY=c-001)"; rc=$?
[[ $rc == 0 && "$out" == *"TAKE-PAUSED $TOPIC: the topic is paused (by HUM-10 since 2026-11-30T04:00:00Z); no take line"* ]] &&
  [[ "$(n "$REPLY_LOG") $(n "$S/dispatch/take.log") $(n "$SEND_LOG")" == "0 0 0" ]] &&
  pass "1. a paused topic: TAKE-PAUSED, exit 0, no take line, no ledger row, no note" ||
  fail "1. rc=$rc posts=$(n "$REPLY_LOG") ledger=$(n "$S/dispatch/take.log") notes=$(n "$SEND_LOG"): $out"

# ---- 2. auto -----------------------------------------------------------------
printf 'c-002@box-a %s\n' "$(date +%s)" >"$S/dispatch/lease"
out="$(auto)"; rc=$?
[[ $rc == 0 && "$out" == *"TAKE-AUTO skip $TOPIC: topic paused (by HUM-10 since 2026-11-30T04:00:00Z)"* && "$(n "$REPLY_LOG")" == 0 ]] &&
  grep -q "skip topic paused" "$S/dispatch/take-auto.log" &&
  pass "2. do_spl_take_auto skips a paused topic, logged, no take line" || fail "2. rc=$rc posts=$(n "$REPLY_LOG"): $out"

# ---- 3. a deferred take that wakes to a pause --------------------------------
rm -f "$PAUSE_FILE"
printf 'TAKE-POST p-3 %s\n' "$(( $(date +%s) - 298 ))" >"$POST_FILE"
out="$(take ACK_DEFER_S=300)"; rc=$?
[[ $rc == 0 && "$out" == *"TAKE-DEFERRED $TOPIC"* ]] && grep -q "	$TOPIC	p-3	c-002@box-a$" "$S/dispatch/take-defer.pending" &&
  pass "3. a live topic: the take is deferred, its run waits (take-defer.pending)" || fail "3. defer rc=$rc: $out"
: >"$PAUSE_FILE"; : >"$GO"
grep_out() { grep -q "^TAKE-PAUSED $TOPIC" "$S/dispatch/take-defer.out" 2>/dev/null; }
wait_event 30 grep_out && [[ "$(n "$REPLY_LOG") $(n "$S/dispatch/take.log")" == "0 0" ]] &&
  pass "3. the woken run sees the pause: TAKE-PAUSED, no take line, no ledger row" ||
  fail "3. woken run: posts=$(n "$REPLY_LOG") ledger=$(n "$S/dispatch/take.log"): $(cat "$S/dispatch/take-defer.out" 2>&1)"
wait_event 30 env_idle "SPOOL_ROOT=$S" || fail "3. the deferred run did not end"

# ---- 4. CONTROL --------------------------------------------------------------
rm -f "$PAUSE_FILE"
printf 'TAKE-POST p-4 %s\n' "$(date +%s)" >"$POST_FILE"
out="$(take)"; rc=$?
[[ $rc == 0 && "$out" == *"TAKEN $TOPIC by c-002@box-a"* && "$(n "$REPLY_LOG")" == 1 ]] &&
  pass "4. CONTROL: a live topic gets its one take line" || fail "4. live rc=$rc posts=$(n "$REPLY_LOG"): $out"
: >"$PAUSE_FILE.bad"
printf 'TAKE-POST p-5 %s\n' "$(date +%s)" >"$POST_FILE"
out="$(take)"; rc=$?
[[ $rc == 0 && "$out" == *"TAKEN $TOPIC by c-002@box-a"* && "$(n "$REPLY_LOG")" == 2 ]] &&
  pass "4. CONTROL: a pause read with no answer takes as before (fail open)" || fail "4. unread rc=$rc posts=$(n "$REPLY_LOG"): $out"

echo
if (( fails > 0 )); then echo "FAILED: $fails"; exit 1; fi
echo "ALL PASSED"
