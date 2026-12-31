#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_orch_prompt_tick (SPL-7089, TEMPORARY until spec 187 /
# SPL-2398) on a fixture lease.orch, a stub doc export (ORCH_PROMPT_EXPORT_CMD)
# and a stub send (ORCH_PROMPT_SEND records its args and the body).
#   1. The holder comes from the fixture lease (c-001@box-a, this box):
#      DRY_RUN=1 (the default) prints the send and sends nothing.
#   2. DRY_RUN=0: ONE send, from and to the holder, kind task, the fixed task
#      id, no ask, the body is the header line plus the doc; the log line names
#      the msg id.
#   3. An empty (blank) export: refused, FATAL, nothing sent.
#   4. A standby box (the lease names box-b): nothing exported, nothing sent.
#      RED CONTROL: the same lease read as box-b sends (case 2 is box-a).
#   5. A stale lease.orch, none@unreachable, no lease.orch: nothing sent.
#   6. ORCH_PROMPT_TICK=0 in lease.conf: off, nothing sent.
#   7. A send that did not deliver (exit 13): rc 1, FATAL.
#   8. The manifest row runs the cron script every 2 hours, marked desk and
#      TEMPORARY with its replacement named.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
NOW=1796236339
DOC=be6e6b23-420f-4866-b83a-8f3b9d6743c5

mkdir -p "$T/spool/dispatch"
printf '# 1 Purpose and cadence\n\nReview long-waiting spawn-queue rows.\n' >"$T/doc.md"
cat >"$T/export" <<E
#!/bin/sh
echo "export \$*" >>"$T/export.log"
cat "$T/doc.md"
E
cat >"$T/send" <<E
#!/bin/bash
echo "send \$*" >>"$T/send.log"
while [ \$# -gt 0 ]; do [ "\$1" = --body-file ] && cp "\$2" "$T/sent.body"; shift; done
echo '{"delivery":"local","msg_id":"0a1b2c3d-0000-4000-8000-000000000001","task_id":"orch-2h-queue-review"}'
exit "\${SEND_RC:-0}"
E
chmod +x "$T/export" "$T/send"

reset_case() { rm -f "$T/send.log" "$T/export.log" "$T/sent.body" "$T/spool/dispatch/lease.conf"; echo "c-001@box-a $((NOW - 30))" >"$T/spool/dispatch/lease.orch"; }
tick() {
  SNIPPET='do_spl_orch_prompt_tick' IN_ORC_RUN=spl-orch-prompt-tick in_orc SPOOL_ROOT="$T/spool" ORCH_PROMPT_BOX=box-a \
    ORCH_PROMPT_NOW="$NOW" ORCH_PROMPT_EXPORT_CMD="$T/export" ORCH_PROMPT_SEND="$T/send" "$@" 2>&1
}
sends() { [ -f "$T/send.log" ] && wc -l <"$T/send.log" || echo 0; }

# 1. dry run
reset_case; out="$(tick)"; rc=$?
[ "$rc" = 0 ] && [ "$(sends)" = 0 ] && grep -q "DRY_RUN would: spool-send.sh --from c-001 --to c-001 --kind task --task orch-2h-queue-review --no-ask" <<<"$out" \
  && pass "1. holder c-001@box-a from the fixture lease; DRY_RUN prints the send, sends nothing" || fail "1. (rc=$rc sends=$(sends)): $out"

# 2. the real send
reset_case; out="$(tick DRY_RUN=0)"; rc=$?
[ "$rc" = 0 ] && [ "$(sends)" = 1 ] \
  && grep -q -- "--from c-001 --to c-001 --kind task --task orch-2h-queue-review --no-ask --body-file" "$T/send.log" \
  && pass "2. DRY_RUN=0: one send to the holder, kind task, the fixed task id, no ask" || fail "2. (rc=$rc): $(cat "$T/send.log" 2>/dev/null) $out"
grep -q "^Scheduled prompt .*Qto doc $DOC\$" "$T/sent.body" 2>/dev/null && grep -q '^Review long-waiting spawn-queue rows.$' "$T/sent.body" \
  && grep -q "export $DOC" "$T/export.log" && pass "2. the body is the header line plus the exported doc" || fail "2. body: $(cat "$T/sent.body" 2>/dev/null)"
[ "$(grep -c 'orch-prompt-tick' <<<"$out")" = 1 ] && grep -q "OK orch-prompt-tick: doc $DOC sent to c-001@box-a on task orch-2h-queue-review, msg 0a1b2c3d-0000-4000-8000-000000000001" <<<"$out" \
  && pass "2. one log line, naming the msg id" || fail "2. log: $out"

# 3. empty export
reset_case; printf '  \n\n' >"$T/doc.md"; out="$(tick DRY_RUN=0)"; rc=$?
[ "$rc" != 0 ] && [ "$(sends)" = 0 ] && grep -q "FATAL orch-prompt-tick: the export of doc $DOC is empty, nothing sent" <<<"$out" \
  && pass "3. an empty export: refused, nothing sent" || fail "3. (rc=$rc sends=$(sends)): $out"
printf '# 1 Purpose and cadence\n\nReview long-waiting spawn-queue rows.\n' >"$T/doc.md"

# 4. standby box, and its red control
reset_case; echo "c-001@box-b $((NOW - 30))" >"$T/spool/dispatch/lease.orch"; out="$(tick DRY_RUN=0)"; rc=$?
[ "$rc" = 0 ] && [ "$(sends)" = 0 ] && [ ! -f "$T/export.log" ] && grep -q "the orch role is held on box-b (c-001@box-b): its box sends, not box-a" <<<"$out" \
  && pass "4. a standby box: nothing exported, nothing sent" || fail "4. (rc=$rc sends=$(sends)): $out"
out="$(tick DRY_RUN=0 ORCH_PROMPT_BOX=box-b)"
[ "$(sends)" = 1 ] && pass "4. RED CONTROL: the same lease read on box-b sends" || fail "4. red control: $out"

# 5. stale, nobody, no mirror
reset_case; echo "c-001@box-a $((NOW - 181))" >"$T/spool/dispatch/lease.orch"; out="$(tick DRY_RUN=0)"
[ "$(sends)" = 0 ] && grep -q "older than 180s" <<<"$out" && pass "5. a stale lease.orch: nothing sent" || fail "5. stale: $out"
reset_case; echo "none@unreachable $NOW" >"$T/spool/dispatch/lease.orch"; out="$(tick DRY_RUN=0)"
[ "$(sends)" = 0 ] && grep -q "nobody holds the orch role" <<<"$out" && pass "5. none@unreachable: nothing sent" || fail "5. none: $out"
reset_case; rm -f "$T/spool/dispatch/lease.orch"; out="$(tick DRY_RUN=0)"; rc=$?
[ "$rc" = 0 ] && [ "$(sends)" = 0 ] && grep -q "no .*lease.orch (no fleet lease here)" <<<"$out" && pass "5. no lease.orch: nothing sent" || fail "5. no mirror: $out"

# 6. switched off
reset_case; printf 'LEASE_ORCH=c-001\nORCH_PROMPT_TICK=0\n' >"$T/spool/dispatch/lease.conf"; out="$(tick DRY_RUN=0)"
[ "$(sends)" = 0 ] && [ ! -f "$T/export.log" ] && grep -q "off (ORCH_PROMPT_TICK=0" <<<"$out" && pass "6. ORCH_PROMPT_TICK=0: off, nothing sent" || fail "6. off: $out"

# 7. a send that did not deliver
reset_case; out="$(tick DRY_RUN=0 SEND_RC=13)"; rc=$?
[ "$rc" = 1 ] && grep -q "FATAL orch-prompt-tick: the prompt did NOT reach c-001@box-a (spool-send exit 13)" <<<"$out" \
  && pass "7. an undelivered send: rc 1, FATAL" || fail "7. (rc=$rc): $out"

# 8. the wiring
M="$PROJ_ROOT/cnf/box-crons/box-crons.manifest"
grep -qE '^orch-prompt-tick +\| 13 \*/2 \* \* \* +\| src/bash/scripts/orch-prompt-tick-cron.sh +\| orch-prompt-tick/cron.log +\| +\| desk \| \| UTC$' "$M" \
  && [ -x "$PROJ_ROOT/src/bash/scripts/orch-prompt-tick-cron.sh" ] && pass "8. the manifest row runs the cron script every 2 hours, marked desk" || fail "8. manifest row"
grep -q 'TEMPORARY.*SPL-2398' <<<"$(grep -B3 '^orch-prompt-tick ' "$M" | tr '\n' ' ')" && pass "8. the row is marked TEMPORARY, its replacement named" || fail "8. TEMPORARY comment"

[ "$fails" -eq 0 ] && { echo "OK spl-orch-prompt-tick"; exit 0; }
echo "FAILED: $fails"; exit 1
