#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_issue_move, part 2 of SPL-10083: the complete read, the
# dry run. The hub is a fake: issues as JSON files per workspace, a discussion's
# posts as the hub holds them ($H/hub/<task>) and as the desk's box reads them
# ($H/box/<task>). The count is parsed by the real code (sim_agent_count and
# issue-move.py agent-count) from what the stubbed reader prints. Invented
# issues only.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
export IN_ORC_RUN="spl-issue-move spl-issue-move-read"
fails=0

S="$T/spool" H="$T/hub"
mkdir -p "$S/dispatch" "$H/t1" "$H/acme" "$H/hub" "$H/box" "$H/seen" "$T/tmpd"
printf '%s\n' LEASE_MASTER=c-002 LEASE_ENV=dev LEASE_TENANT=t1 >"$S/dispatch/lease.conf"
printf 'acme\tdev\tacme-site\t%s/wsrepo\t-\thttps://site.example.com\tc-900\tbox-a\n' "$T" >"$S/workspace-repos.tsv"
p() { printf '{"msg_id":"%s","from":"%s","ts":"2026-12-02T%s:00:00Z","body":"%s"}\n' "$@"; }
printf '%s\n' '{"key":"SPL-2","title":"Sample child","status":"done","kind":"issue","epic":"SPL-1","task_id":"task-2","priority":2,"dod_ac":"ac met","dod_review":"r","dod_go":"g","dod_checks":"c","dod_trace":"t","dod_deploy":"d","description":"Child text."}' >"$H/t1/SPL-2.json"
printf '%s\n' '{"key":"SPL-3","title":"Archived","status":"diss","archived":true,"kind":"issue","task_id":"task-3"}' >"$H/t1/SPL-3.json"
printf '%s\n' '{"key":"SPL-4","title":"Empty or shut","status":"wip","kind":"issue","task_id":"task-4"}' >"$H/t1/SPL-4.json"
{ p b2 c-233 10 second; p b1 c-002 09 first; p b3 HUM-10 11 third; } | tee "$H/hub/task-2" >"$H/box/task-2"
: >"$H/hub/task-4"; : >"$H/box/task-4"
p d1 c-002 09 only | tee "$H/hub/task-3" >"$H/box/task-3"
printf '%s\n' '{"key":"SPL-6","title":"No discussion","status":"wip","kind":"issue","task_id":""}' >"$H/t1/SPL-6.json"
printf '%s\n' '{"key":"SPL-8","title":"Another issue","status":"wip","kind":"issue","task_id":"task-3"}' >"$H/t1/SPL-7.json"
# task-5: one post of each sender the hub does not count (ws.go onTailCount), and two agent posts.
printf '%s\n' '{"key":"SPL-5","title":"Mixed senders","status":"wip","kind":"issue","task_id":"task-5"}' >"$H/t1/SPL-5.json"
p e1 c-002 08 first e2 c-684 09 answer e3 RSP-01 10 "old answer" e4 GST-7 11 guest e5 ALL-0 12 all e6 HUM-10 13 human e7 c-233 14 last | tee "$H/hub/task-5" >"$H/box/task-5"
printf '%s\n' '{"key":"ACME-1","kind":"epic","status":"wip"}' >"$H/acme/ACME-1.json"
printf '%s\n' '{"key":"ACME-2","kind":"issue","status":"wip"}' >"$H/acme/ACME-2.json"
printf '%s\n' '{"key":"ACME-3","kind":"feature","status":"done"}' >"$H/acme/ACME-3.json"

STUBS='spl_desk_box_default() { echo box-a; }
sim_hub() { local t="SIM_${1}_TENANT"; echo "${!t} $2 $4" >>"$H/calls.log"; local f="$H/${!t}/$4.json"
  [[ "$2" == get && -f "$f" ]] || { echo "FATAL spool issue $2: not_found"; return 1; }; jq -c "{result: {issue: .}}" "$f"; }
sim_tail() {
  if [[ "${3:-}" == --agent-count ]]; then
    [[ -z "${COUNT_FAIL:-}" ]] || { echo "dial tcp: connection refused" >&2; return 1; }
    if [[ -n "${COUNT_SAYS:-}" ]]; then echo "$COUNT_SAYS"; return 0; fi
    echo "{\"task_id\":\"$2\",\"agents\":$(jq -s "[.[] | select(.from | test(\"^(HUM-|GST-|RSP-)|^(ALL-0|c-684)$\") | not)] | length" "$H/hub/$2")}"; return 0
  fi
  if [[ -n "${HOLD_PIDF:-}" ]]; then echo "$BASHPID" >"$HOLD_PIDF"; while :; do sleep 0.05; done; fi
  cp "$SIM_TMP"/*.json "$H/seen/"; cat "$H/box/$2"
}
'
run() { SNIPPET="${STUBS}${CALL:-do_spl_issue_move}" in_orc SPOOL_ROOT="$S" H="$H" TMPDIR="$T/tmpd" TO_TENANT=acme "$@" >"$T/o" 2>&1; rc=$?; }
writes() { grep -cv ' get ' "$H/calls.log" 2>/dev/null || true; }

# 1. The plan: every field of SPL-2 by name and, in the file part 3 copies, by value; every post oldest first with its author, the humans named.
run ISSUE_KEY=SPL-2,SPL-3
[[ $rc -eq 0 && "$(writes)" == 0 && -z "$(ls -A "$T/tmpd")" ]] &&
  grep -qP '^SPL-2\tdone\tissue\tepic SPL-1\t3 posts \(2 agent, the hub.s count; 1 human/guest/responder post\(s\) read, not in the hub.s count, unproven: HUM-10 x1\)\tdod 6/6\tfields description,dod_ac,dod_checks,dod_deploy,dod_go,dod_review,dod_trace,epic,key,kind,priority,status,task_id,title\tSample child$' "$T/o" &&
  cmp -s <(jq -S . "$H/t1/SPL-2.json") <(jq -S . "$H/seen/SPL-2.json") &&
  [[ "$(grep -P '^SPL-2\tpost' "$T/o" | cut -f2,3 | paste -sd'|')" == "post 1	c-002|post 2	c-233|post 3	HUM-10" ]] &&
  grep -qP '^SPL-3\tdiss, archived\tissue\tepic -\t1 posts' "$T/o" &&
  pass "1. plan per key: every field, dod 6/6, posts in order with authors, humans named; an archived issue planned; nothing written" || fail "1. (rc=$rc): $(cat "$T/o")"

# 1b. An answer that names no discussion, or that is another issue, is refused; a key in lower case is the same key.
run ISSUE_KEY=SPL-6
[[ $rc -ne 0 ]] && grep -q '^FATAL refused: SPL-6: the answer of t1 names no discussion' "$T/o" && ! grep -qP '^SPL-6\t' "$T/o" && pass "1b. an empty task_id: refused, not planned with 0 posts" || fail "1b. task_id (rc=$rc): $(cat "$T/o")"
run ISSUE_KEY=SPL-7
[[ $rc -ne 0 ]] && grep -q '^FATAL refused: SPL-7: the answer of t1 is not the issue SPL-7' "$T/o" && ! grep -qP '^SPL-[78]\t' "$T/o" && pass "1b. the answer is another issue: refused" || fail "1b. key (rc=$rc): $(cat "$T/o")"
run ISSUE_KEY=spl-3
[[ $rc -eq 0 ]] && grep -qP '^SPL-3\t' "$T/o" && pass "1b. spl-3 is SPL-3" || fail "1b. lower case (rc=$rc): $(cat "$T/o")"

# 2. 0 posts read, count 0, on an issue with a discussion: refused, unless ISSUE_MOVE_EMPTY_OK names it.
run ISSUE_KEY=SPL-4
[[ $rc -ne 0 ]] && grep -q '^FATAL refused: SPL-4: its discussion task-4 reads 0 posts and the hub counts 0' "$T/o" && ! grep -qP '^SPL-4\t' "$T/o" &&
  pass "2. 0 posts and count 0: refused (a closed door reads 0 too)" || fail "2. (rc=$rc): $(cat "$T/o")"
run ISSUE_KEY=SPL-4 ISSUE_MOVE_EMPTY_OK=SPL-9,SPL-4
[[ $rc -eq 0 ]] && grep -qP '^SPL-4\twip\tissue\tepic -\t0 posts' "$T/o" && pass "2. ISSUE_MOVE_EMPTY_OK names it: planned" || fail "2. ok (rc=$rc): $(cat "$T/o")"

# 3. The hub holds a post the box does not: refused; the other key still planned, rc not 0.
p b4 c-555 12 elsewhere >>"$H/hub/task-2"
run ISSUE_KEY=SPL-2,SPL-3
[[ $rc -ne 0 ]] && grep -q '^FATAL refused: SPL-2: the hub holds 3 agent post(s) of its discussion task-2, the t1 desk of box box-a reads 2 (1 human' "$T/o" &&
  ! grep -qP '^SPL-2\t' "$T/o" && grep -qP '^SPL-3\t' "$T/o" &&
  pass "3. a post the box does not hold: refused in one line, the other key planned, rc $rc" || fail "3. (rc=$rc): $(cat "$T/o")"
sed -i '$d' "$H/hub/task-2"
# The hub counts no responder (c-684, RSP-*), guest, ALL-0 or human post. The box reads one of each and
# misses ONE agent post, so counting any one of them by mistake makes 2 = 2 and hides the missing post.
U='5 human/guest/responder post(s) read, not in the hub.s count, unproven: ALL-0 x1, GST-7 x1, HUM-10 x1, RSP-01 x1, c-684 x1'
run ISSUE_KEY=SPL-5
[[ $rc -eq 0 ]] && grep -q "^SPL-5.wip.issue.epic -.7 posts (2 agent, the hub.s count; $U)" "$T/o" &&
  pass "3. responder, guest, ALL-0 and human posts, all read: planned, 2 agent posts counted" || fail "3. mixed (rc=$rc): $(cat "$T/o")"
CALL='SPL_RSP_AGENT=c-999; do_spl_issue_move' run ISSUE_KEY=SPL-5
[[ $rc -ne 0 ]] && grep -q 'the hub holds 2 agent post(s) of its discussion task-5, the t1 desk of box box-a reads 3 ' "$T/o" && pass "3. the responder is SPL_RSP_AGENT, not a fixed id" || fail "3. responder (rc=$rc): $(cat "$T/o")"
sed -i '/"from":"c-233"/d' "$H/box/task-5"
run ISSUE_KEY=SPL-5
[[ $rc -ne 0 ]] && grep -q "^FATAL refused: SPL-5: the hub holds 2 agent post(s) of its discussion task-5, the t1 desk of box box-a reads 1 ($U)" "$T/o" && ! grep -qP '^SPL-5\t' "$T/o" &&
  pass "3. the same with one agent post missing: refused, no uncounted post stands in for it" || fail "3. mixed, one missing (rc=$rc): $(cat "$T/o")"

# 4. The count read fails: refused, never 0. The real parse: 3 from the reader's line, an error for {}.
run ISSUE_KEY=SPL-2 COUNT_FAIL=1
[[ $rc -ne 0 ]] && grep -q "^FATAL refused: SPL-2: the hub's count of its discussion task-2 could not be read in t1, never taken as 0 (1 human" "$T/o" && ! grep -qP '^SPL-2\t' "$T/o" &&
  pass "4. count unreadable: refused with the FATAL line" || fail "4. (rc=$rc): $(cat "$T/o")"
CALL='SIM_PY="$PROJ_PATH/src/bash/scripts/issue-move.py"; sim_agent_count FROM t; echo "rc=$?"' run COUNT_SAYS='{"task_id":"t","agents":3}'
[[ "$(cat "$T/o")" == $'3\nrc=0' ]] && pass "4. parse: {\"task_id\":\"t\",\"agents\":3} -> 3" || fail "4. parse 3: $(cat "$T/o")"
CALL='SIM_PY="$PROJ_PATH/src/bash/scripts/issue-move.py"; sim_agent_count FROM t; echo "rc=$?"' run COUNT_SAYS='{}'
[[ "$(cat "$T/o")" == "rc=1" ]] && pass "4. parse: {} -> an error, no count" || fail "4. parse {}: $(cat "$T/o")"
run ISSUE_KEY=SPL-4 COUNT_SAYS='{}' ISSUE_MOVE_EMPTY_OK=SPL-4
[[ $rc -ne 0 ]] && grep -q "could not be read in t1, never taken as 0" "$T/o" && pass "4. an answer with no count is refused, not 0, even with ISSUE_MOVE_EMPTY_OK" || fail "4. {} key (rc=$rc): $(cat "$T/o")"

# 5. TO_EPIC unknown, not an epic or feature, closed: refused before any issue read; an open epic passes.
for c in "ACME-9|no such issue" "ACME-2|is a issue, not an epic or a feature" "ACME-3|is closed (done)"; do
  : >"$H/calls.log"; run ISSUE_KEY=SPL-2 TO_EPIC="${c%%|*}"
  [[ $rc -ne 0 && "$(grep -c '^t1 ' "$H/calls.log")" == 0 ]] && grep -q "^FATAL refused: TO_EPIC ${c%%|*} .*${c#*|}" "$T/o" &&
    pass "5. TO_EPIC ${c%%|*}: refused, no issue read" || fail "5. ${c%%|*} (rc=$rc): $(cat "$T/o")"
done
run ISSUE_KEY=SPL-2 TO_EPIC=ACME-1
[[ $rc -eq 0 ]] && grep -qP '^SPL-2\tdone\tissue\tepic ACME-1\t' "$T/o" && pass "5. an open epic: planned under it" || fail "5. ok (rc=$rc): $(cat "$T/o")"

# 6. A TERM mid-read leaves no issue text behind.
rm -rf "$T/pid" "$T"/tmpd/*; run ISSUE_KEY=SPL-2 HOLD_PIDF="$T/pid" & bg=$!
if wait_event 20 test -s "$T/pid" && ls "$T"/tmpd/*/SPL-2.json >/dev/null 2>&1; then
  kill -TERM "$(cat "$T/pid")"; wait "$bg"
  [[ -z "$(ls -A "$T/tmpd")" ]] && pass "6. TERM: the temp dir with the issue text is gone" || fail "6. left: $(find "$T/tmpd")"
else kill "$bg"; fail "6. the read never held"; fi

# 7. Neither 0 nor 1 is refused in one line, nothing read (DRY_RUN=0: spl-issue-move-copy.tst.sh).
: >"$H/calls.log"; run ISSUE_KEY=SPL-2 DRY_RUN=no
[[ $rc -ne 0 && ! -s "$H/calls.log" && "$(wc -l <"$T/o")" == 1 ]] && grep -q 'DRY_RUN must be 0 or 1' "$T/o" &&
  pass "7. DRY_RUN=no: refused in one line, nothing read" || fail "7. (rc=$rc): $(cat "$T/o")"

[[ $fails -eq 0 ]] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
