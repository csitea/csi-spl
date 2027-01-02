#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_review_verify (spec 206 F2, row R05, SPL-7812): the box that
#          does not hold the dispatch lease verifies the R7 PASS lines whose
#          reviewer or author is on it, and sends the lease holder one
#          `review-verified:` note as its role seat 1 only. A sandbox: its own
#          SPOOL_ROOT (lease on boxa, this box boxb), a repo with the reviewed
#          sha, a reviewer session log; the sender is a stub that logs its
#          args. do_spl_review_line_check runs for real. No network, no hub,
#          no live spool.
#     1. GREEN a PASS from a reviewer on this box (its outbox), the author
#        here: one note from role seat 1 to the holder, task review-verify,
#        `review-verified: <msg> <sha> line=ok author-brief=<sha256>`, the
#        brief's text with it, a VERIFIED row; the next run sends nothing
#     2. RED CONTROL a line whose reviewer and author are on another box: no
#        note, one SKIP row, never looked at again
#     3. the author here, the reviewer on another box (its PASS in a local
#        inbox): a note, and `line=rc2` (the log is not here), never ok
#     4. RED CONTROL the line check exits non-zero (the log never ran the
#        test): `line=rc<n>`, never line=ok
#     5. the author brief the reviewer read: its `Author brief:` line
#        (dispatch/briefs) wins over the lifetime brief; neither -> none
#     6. the sender is role seat 1 only: LEASE_ORCH of another seat number is
#        not used; the seat follows lease.conf's LEASE_ORCH when it is seat 1
#     7. the lease on this box, stale, none -> nothing read, nothing sent
#     8. the dry run prints PLAN, sends and writes nothing
#     9. a failed send writes no VERIFIED row: the next run tries again;
#        an exit 6 (delivered, pane not rung) counts as sent
#    10. the scan: a FAIL is not read; a message older than
#        REVIEW_VERIFY_MAX_AGE is not read; one message in both the sender's
#        outbox and a receiver's inbox -> one note; a line whose sender is not
#        its reviewer is not read
#    11. a reviewer that retired before the run (SPL-8328; its dir moved to
#        .retired/<id>.<spawned>): one note, line=ok, the same author brief
#        hash as a live one; never a second note, neither for a message
#        verified while the reviewer was live; too old, in a retired inbox, or
#        in a dir that is no retired generation: not read
#    12. author=<id>@<box>, branch=<branch>, task=<task> in the header:
#        included when known (author on this box or @<box> in the row),
#        author= omitted when the author's box is unknown
#    13. review depth short (SPL-8334): a `docs-only:` land request sent by
#        its author on this box -> one note, line=ok, the author's lifetime
#        brief hash and text; RED CONTROL depth full (today) -> no note,
#        nothing written; the cnf key short / full / missing read the same
#        way; an author on another box -> SKIP; a line sent by another
#        agent than its author -> not read
#    14. one note per reviewer + sha + verdict (SPL-8831): the reviewer's
#        copies to the author, to c-001 and to the holder (3 msg_ids) -> ONE
#        note naming the holder's copy, the other two logged dup-of, never
#        sent on a later run (RED on the per-message code: 3 notes); two
#        reviewers on one sha -> 2 notes; a FAIL then a PASS of one reviewer
#        -> 1 (a FAIL is never verified), a PASS on a new sha (new round) -> 2;
#        the holder's copy seen only after a note named another copy -> its
#        own note, a later copy -> none; a failed send of the holder's copy
#        sends no other copy that run; the dry run plans the dups; review-go's
#        note reader (_spl_review_go_vnote) takes the note for the holder's
#        msg_id, and for another copy of the verdict only when it is given
#        that copy's review line and the bytes are the same (SPL-9193);
#        a corrected line to a seat that is not the holder (SPL-10357) -> its
#        own note (RED before: dup-of the first), also when the lease moved
#        in between or the send failed once; an old log row covers it
#    15. the id used again (R7 W1): the note carries the author brief of the
#        generation that sent the PASS, not of a newer retired one, nor of
#        the live seat that has the id now
#    16. the repo of the sha (SPL-10305): no REVIEW_LINE_REPO, the sha in a
#        second repo that a landed_repos row names (a missing clone listed
#        first) -> line=ok (RED before: this checkout only, rc1); the sha in
#        no repo known here -> line=rc1 and a third line `line-reason:` that
#        names no repo
#    17. the cost (SPL-10288), counted in processes: a run loads only the run
#        files of RV_RUN and no function is missing. CONTROL: every run file (RED)
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
FUNC="${REVIEW_VERIFY_FUNC:-$PROJ_ROOT/src/bash/run/spl-review-verify.func.sh}"
NOW=2026-12-12T12:00:00Z
TASK=1c120227-ce10-5ffd-895a-2168872fce83
S="$T/s/spool"
VLOG="$S/dispatch/review-verify.log"
G=(git -c user.name=t -c user.email=t@example.com -c init.defaultBranch=master)
printf '#!/bin/bash\necho "SEND $*" >>"$SEND_LOG"\nwhile [ $# -gt 0 ]; do [ "$1" = --body ] && printf "%%s" "$2" >"$SEND_LOG.body"; shift; done\nexit "${SEND_RC:-0}"\n' >"$T/send.sh"
"${G[@]}" init -q "$T/repo"
echo a >"$T/repo/a.txt" && "${G[@]}" -C "$T/repo" add a.txt && "${G[@]}" -C "$T/repo" commit -qm base
SHA=$("${G[@]}" -C "$T/repo" rev-parse HEAD)
reset() {
  rm -rf "$T/s" && mkdir -p "$S/dispatch/briefs" "$T/s/logs"
  printf '%s %s\n' "${1:-c-002@boxa}" "$(( $(date +%s) - ${2:-5} ))" >"$S/dispatch/lease"
  printf 'LEASE_ORCH=%s\nLEASE_MACHINE=%s\nLEASE_ENV=prd\n' "${3:-c-001}" "${4:-boxb}" >"$S/dispatch/lease.conf"
  : >"$T/s/sent.log"
  rbrief g-111 "c-222@boxb (claude), SPL-1"
  abrief c-222 "Do: a small orc fix. Tests green."
  rlog g-111 "bash csi-spl-orc/src/bash/tests/foo.tst.sh"
}
rbrief() {
  mkdir -p "$S/$1/lifetime"
  printf '# Lane brief: review\n\n| author | review branch | sha | task |\n|---|---|---|---|\n| %s | review/c-222-x | %s | %s |\n%s\n' \
    "$2" "${SHA:0:12}" "$TASK" "${3:-}" >"$S/$1/lifetime/brief.md"
}
abrief() { mkdir -p "$S/$1/lifetime"; printf '# Lane brief\n\n%s\n' "$2" >"$S/$1/lifetime/brief.md"; }
rlog() {
  mkdir -p "$T/s/logs/-opt-csi-csi-spl-wt-$1"
  python3 -c 'import json,sys; print(json.dumps({"type":"assistant","input":{"command":sys.argv[1]}}))' "$2" \
    >"$T/s/logs/-opt-csi-csi-spl-wt-$1/s.jsonl"
}
line() {
  printf 'review: %s@%s grok %s %s ran: bash csi-spl-orc/src/bash/tests/foo.tst.sh | read: 1 PASS 0 failures | log: %s@%s:%s' \
    "$1" "${2:-boxb}" "${3:-PASS}" "$SHA" "$1" "${2:-boxb}" "$T/s/logs/-opt-csi-csi-spl-wt-$1/s.jsonl"
}
# msg <stamp> <from> <body> <msg_id> <mailbox dir> [kind] [to]
msg() {
  mkdir -p "$S/$5"
  local f="$S/$5/$1--${2%@*}--review-${4:0:8}.json"
  python3 -c 'import json,sys; print(json.dumps({"body":sys.argv[1],"files":[],"from":sys.argv[2],"kind":sys.argv[5],
    "msg_id":sys.argv[3],"task_id":sys.argv[4],"to":sys.argv[7],"ts":sys.argv[6],"v":1}))' \
    "$3" "$2" "$4" "$TASK" "${6:-result}" "${1:0:4}-${1:4:2}-${1:6:2}T${1:9:2}:${1:11:2}:${1:13:2}Z" "${7:-c-002@boxa}" >"$f"
  echo "$f"
}
# The run files the cases reach, read from an xtrace of every case (SPL-10288):
# all 883 cost about 1 s in each of 67 shells. Empty = every run file. A
# function none of them has is written to $MISSING (case 17).
export RV_RUN="spl-dispatch-lease spl-lane-issue spl-review-go spl-review-line-check spl-review-line-shown spl-review-verify"
export MISSING="$T/missing"
command_not_found_handle() { [[ "$1" != @(_spl|spl|spool|do|li)_* ]] || echo "$1" >>"$MISSING"; echo "$1: command not found" >&2; return 127; }
# shellcheck disable=SC1090 # the files of a list
load_orc() {
  local f
  for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh; do source "$f"; done
  for f in ${RV_RUN:-$(cd "$PROJ_PATH/src/bash/run" && printf '%s ' *.func.sh)}; do
    f="$PROJ_PATH/src/bash/run/${f%.func.sh}.func.sh"
    [[ -f "$f" ]] || { echo "FATAL RV_RUN: no file $f"; exit 97; }
    source "$f"
  done
}
export -f command_not_found_handle load_orc
run() {
  # shellcheck disable=SC2016 # the script is single-quoted on purpose
  env PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" SPOOL_ROOT="$S" SPL_STATE_DIR="$T/s/state" \
    REVIEW_VERIFY_NOW="$NOW" REVIEW_VERIFY_SEND="$T/send.sh" SEND_LOG="$T/s/sent.log" REVIEW_LINE_REPO="$T/repo" \
    REVIEW_LINE_BOX=boxb SPL_ROLE_VENDOR=claude DRY_RUN=0 REVIEW_DEPTH_DOCS=full "$@" bash -c '
    set -uo pipefail
    do_log() { read -r type_of_msg action rest_of_msg <<<"$*"; msg=" [$type_of_msg] $*"; echo "$*"; }
    do_require_bin() { return 0; }
    load_orc
    source "$0" || { echo "FATAL cannot source $0"; exit 97; }
    _spl_review_go_lanes() { return 1; }
    eval "${RUN_PRE:-}"
    do_spl_review_verify' "$FUNC" >"$T/out" 2>&1
}
count() { local n; n=$(grep -c -- "${2:-.}" "$1" 2>/dev/null); echo "${n:-0}"; }
notes() { count "$T/s/sent.log" ' --kind note --task review-verify '; }
hash_of() { sha256sum "$1" | cut -d' ' -f1; }
M1=01000000-0000-4000-8000-000000000001

# --- 1. GREEN: reviewer and author here -------------------------------------
reset
msg 20261212T115900Z g-111 "$(line g-111)"$'\n\nN1 none.' "$M1" g-111/outbox >/dev/null
run; rc=$?
want="review-verified: $M1 $SHA line=ok author-brief=$(hash_of "$S/c-222/lifetime/brief.md")"
if (( rc == 0 )) && [[ $(notes) == 1 ]] && grep -qF -- "SEND --from c-001 --to c-002@boxa --kind note --task review-verify --body $want" "$T/s/sent.log" &&
  grep -qF 'Do: a small orc fix. Tests green.' "$T/s/sent.log"; then
  pass "1. GREEN: one review-verified note from role seat 1 to the holder, line=ok, the brief hash and text"
else fail "1. rc=$rc sent=$(cat "$T/s/sent.log") out=$(tail -4 "$T/out")"; fi
grep -qE "^VERIFIED [^ ]+ $M1 $SHA line=ok author-brief=[0-9a-f]{64} to=c-002@boxa key=g-111@boxb:$SHA:PASS:[0-9a-f]{64} copy=holder$" "$VLOG" &&
  pass "1. the VERIFIED row" || fail "1. log=$(cat "$VLOG" 2>/dev/null)"
run; [[ $(notes) == 1 ]] && pass "1. the next run sends nothing more" || fail "1. resent: $(cat "$T/s/sent.log")"

# --- 2. RED CONTROL: reviewer and author on other boxes ----------------------
reset
rbrief g-111 "c-222@boxc (claude), SPL-1"
msg 20261212T115900Z g-111@boxc "$(line g-111 boxc)" "$M1" c-444/inbox >/dev/null
run RUN_PRE='_spl_review_go_brief() { echo "$SPOOL_ROOT/g-111/lifetime/brief.md"; }'; rc=$?
if [[ $(notes) == 0 && $(count "$VLOG" "^SKIP [^ ]* $M1 reviewer=g-111@boxc author=c-222@boxc") == 1 ]]; then
  pass "2. RED CONTROL: a line whose reviewer and author are on another box: no note, one SKIP row"
else fail "2. rc=$rc sent=$(cat "$T/s/sent.log") log=$(cat "$VLOG" 2>/dev/null) out=$(tail -3 "$T/out")"; fi
run RUN_PRE='_spl_review_go_brief() { echo "$SPOOL_ROOT/g-111/lifetime/brief.md"; }'
[[ $(notes) == 0 && $(count "$VLOG" "^SKIP ") == 1 ]] && pass "2. a skipped line is not looked at again" || fail "2. log=$(cat "$VLOG")"
reset
rm -rf "$S/c-222"
msg 20261212T115900Z g-111@boxc "$(line g-111 boxc)" "$M1" c-444/inbox >/dev/null
run; [[ $(notes) == 0 && $(count "$VLOG" "author=unknown@unknown") == 1 ]] &&
  pass "2. a remote reviewer whose brief is unread here: no note" || fail "2. unknown sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"

# --- 3. the author here, the reviewer elsewhere ------------------------------
reset
msg 20261212T115900Z g-111@boxc "$(line g-111 boxc)" "$M1" c-222/inbox >/dev/null
run RUN_PRE='_spl_review_go_brief() { echo "$SPOOL_ROOT/g-111/lifetime/brief.md"; }'
if [[ $(notes) == 1 ]] && grep -qF "review-verified: $M1 $SHA line=rc2 author-brief=$(hash_of "$S/c-222/lifetime/brief.md")" "$T/s/sent.log"; then
  pass "3. the author here, the log on boxc: a note with line=rc2, the author's brief hash"
else fail "3. sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"; fi

# --- 4. RED CONTROL: the line check exits non-zero ----------------------------
reset
rlog g-111 "git status"
msg 20261212T115900Z g-111 "$(line g-111)" "$M1" g-111/outbox >/dev/null
run
if [[ $(notes) == 1 ]] && grep -qE "review-verified: $M1 $SHA line=rc[1-9][0-9]* " "$T/s/sent.log" &&
  ! grep -q 'line=ok' "$T/s/sent.log" "$VLOG"; then
  pass "4. RED CONTROL: the line check failed (the test never ran): line=rc<n>, never line=ok"
else fail "4. sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"; fi

# --- 5. which author brief ---------------------------------------------------
reset
printf '# Placed brief of c-222\n\nDo the placed thing.\n' >"$S/dispatch/briefs/c-222-x.md"
rbrief g-111 "c-222@boxb (claude), SPL-1" "Author brief: \`$S/dispatch/briefs/c-222-x.md\`"
msg 20261212T115900Z g-111 "$(line g-111)" "$M1" g-111/outbox >/dev/null
run
grep -qF "author-brief=$(hash_of "$S/dispatch/briefs/c-222-x.md")" "$T/s/sent.log" && grep -qF 'Do the placed thing.' "$T/s/sent.log" &&
  pass "5. the reviewer brief's Author brief: line wins: its hash and text" || fail "5. sent=$(cat "$T/s/sent.log")"
reset
rm -rf "$S/c-222"
msg 20261212T115900Z g-111 "$(line g-111)" "$M1" g-111/outbox >/dev/null
run
grep -qF "review-verified: $M1 $SHA line=ok author-brief=none" "$T/s/sent.log" && ! grep -q -- '--- author brief' "$T/s/sent.log" &&
  pass "5. no author brief here: author-brief=none, no text" || fail "5. none sent=$(cat "$T/s/sent.log")"

# --- 6. role seat 1 only -----------------------------------------------------
reset c-002@boxa 5 c-003
msg 20261212T115900Z g-111 "$(line g-111)" "$M1" g-111/outbox >/dev/null
run
grep -qF -- 'SEND --from c-001 --to c-002@boxa ' "$T/s/sent.log" && ! grep -qF -- '--from c-003' "$T/s/sent.log" &&
  pass "6. LEASE_ORCH naming seat 003: the note still goes from role seat 1 (c-001)" || fail "6. sent=$(cat "$T/s/sent.log")"
reset c-002@boxa 5 g-001
msg 20261212T115900Z g-111 "$(line g-111)" "$M1" g-111/outbox >/dev/null
run
grep -qF -- 'SEND --from g-001 --to c-002@boxa ' "$T/s/sent.log" && pass "6. LEASE_ORCH g-001 (seat 1 on another vendor): sent as g-001" ||
  fail "6. g-001 sent=$(cat "$T/s/sent.log")"

# --- 7. the lease ------------------------------------------------------------
for c in "c-002@boxb 5:held on this box" "c-002@boxa 99999:stale" "none 5:none"; do
  reset "${c%% *}" "$(cut -d' ' -f2 <<<"${c%%:*}")"
  msg 20261212T115900Z g-111 "$(line g-111)" "$M1" g-111/outbox >/dev/null
  run; rc=$?
  (( rc == 0 )) && [[ $(notes) == 0 && ! -s "$VLOG" ]] || fail "7. lease ${c#*:}: rc=$rc sent=$(cat "$T/s/sent.log")"
done
pass "7. the lease on this box, stale or none: nothing sent, nothing written"

# --- 8. dry run --------------------------------------------------------------
reset
msg 20261212T115900Z g-111 "$(line g-111)" "$M1" g-111/outbox >/dev/null
run DRY_RUN=1
[[ $(notes) == 0 && ! -s "$VLOG" ]] && grep -qF "PLAN NOTE to c-002@boxa from c-001: review-verified: $M1 $SHA line=ok" "$T/out" &&
  pass "8. dry run: PLAN only, nothing sent or written" || fail "8. out=$(cat "$T/out")"

# --- 9. send failures --------------------------------------------------------
reset
msg 20261212T115900Z g-111 "$(line g-111)" "$M1" g-111/outbox >/dev/null
run SEND_RC=1
[[ $(notes) == 1 && ! -s "$VLOG" ]] && pass "9. a failed send writes no VERIFIED row" || fail "9. log=$(cat "$VLOG" 2>/dev/null)"
run; [[ $(notes) == 2 && $(count "$VLOG" '^VERIFIED ') == 1 ]] && pass "9. the next run tries again and records it" || fail "9. retry log=$(cat "$VLOG")"
reset
msg 20261212T115900Z g-111 "$(line g-111)" "$M1" g-111/outbox >/dev/null
run SEND_RC=6; run
[[ $(notes) == 1 && $(count "$VLOG" '^VERIFIED ') == 1 ]] && pass "9. exit 6 (delivered, pane not rung) counts as sent" || fail "9. rc6 sent=$(cat "$T/s/sent.log")"

# --- 10. the scan ------------------------------------------------------------
reset
msg 20261212T115900Z g-111 "$(line g-111 boxb FAIL)" 02000000-0000-4000-8000-000000000002 g-111/outbox >/dev/null
msg 20261212T100000Z g-111 "$(line g-111)" 03000000-0000-4000-8000-000000000003 g-111/outbox >/dev/null
msg 20261212T115800Z c-444 "$(line g-111)" 04000000-0000-4000-8000-000000000004 c-444/outbox >/dev/null
msg 20261212T115900Z g-111 "$(line g-111)" "$M1" g-111/outbox >/dev/null
msg 20261212T115901Z g-111 "$(line g-111)" "$M1" c-222/inbox note >/dev/null
run
if [[ $(notes) == 1 ]] && grep -qF "review-verified: $M1 " "$T/s/sent.log" && [[ $(count "$VLOG") == 1 ]]; then
  pass "10. FAIL, too old, not sent by its reviewer: not read; one message in outbox and inbox: one note"
else fail "10. sent=$(cat "$T/s/sent.log") log=$(cat "$VLOG" 2>/dev/null)"; fi
run REVIEW_VERIFY_MAX_AGE=180
[[ $(notes) == 2 ]] && grep -qF 'review-verified: 03000000-0000-4000-8000-000000000003 ' "$T/s/sent.log" &&
  pass "10. a wider REVIEW_VERIFY_MAX_AGE reads the older one" || fail "10. wide sent=$(cat "$T/s/sent.log")"

# --- 11. a retired reviewer ---------------------------------------------------
retire() { mkdir -p "$S/.retired" && mv "$S/$1" "$S/.retired/${2:-$1.20261212T110000Z}"; }
reset
msg 20261212T115900Z g-111 "$(line g-111)" "$M1" g-111/outbox >/dev/null
retire g-111
run; rc=$?
if (( rc == 0 )) && [[ $(notes) == 1 ]] &&
  grep -qF "review-verified: $M1 $SHA line=ok author-brief=$(hash_of "$S/c-222/lifetime/brief.md")" "$T/s/sent.log"; then
  pass "11. a PASS in a retired reviewer's outbox: one note, line=ok, the author's brief hash"
else fail "11. rc=$rc sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"; fi
run; [[ $(notes) == 1 && $(count "$VLOG" '^VERIFIED ') == 1 ]] && pass "11. the next run sends nothing more" ||
  fail "11. resent: $(cat "$T/s/sent.log")"
reset
msg 20261212T115900Z g-111 "$(line g-111)" "$M1" g-111/outbox >/dev/null
run; live=$(notes); retire g-111; run
[[ "$live" == 1 && $(notes) == 1 ]] && pass "11. verified while live, then retired: no second note" ||
  fail "11. live=$live sent=$(cat "$T/s/sent.log")"
reset
msg 20261212T100000Z g-111 "$(line g-111)" 03000000-0000-4000-8000-000000000003 g-111/outbox >/dev/null
msg 20261212T115900Z g-111 "$(line g-111)" 05000000-0000-4000-8000-000000000005 g-111/inbox >/dev/null
retire g-111
msg 20261212T115900Z g-111 "$(line g-111)" 06000000-0000-4000-8000-000000000006 .retired/.pending.g-111/outbox >/dev/null
msg 20261212T115900Z g-111 "$(line g-111)" "$M1" .retired/g-111.20261212T110000Z.2/outbox >/dev/null
run
if [[ $(notes) == 1 ]] && grep -qF "review-verified: $M1 " "$T/s/sent.log"; then
  pass "11. a second generation (.2) is read; too old, a retired inbox, no generation dir: not read"
else fail "11. scan sent=$(cat "$T/s/sent.log") out=$(tail -3 "$T/out")"; fi

# --- 12. author=, branch=, task= in the review-verified header ---------------
reset
msg 20261212T115900Z g-111 "$(line g-111)" "$M1" g-111/outbox >/dev/null
run
if [[ $(notes) == 1 ]] && grep -qF "review-verified: $M1 $SHA line=ok author-brief=$(hash_of "$S/c-222/lifetime/brief.md") author=c-222@boxb branch=review/c-222-x task=$TASK" "$T/s/sent.log"; then
  pass "12. GREEN: author=<id>@<box>, branch=<branch>, task=<task> in the note header"
else fail "12. header sent=$(cat "$T/s/sent.log")"; fi
reset
rbrief g-111 "c-222 (claude), SPL-1"
msg 20261212T115900Z g-111 "$(line g-111)" "$M1" g-111/outbox >/dev/null
run
if [[ $(notes) == 1 ]] && grep -qF "author=c-222@boxb branch=review/c-222-x task=$TASK" "$T/s/sent.log"; then
  pass "12. bare author on this box resolves @boxb and includes author=c-222@boxb"
else fail "12. bare local author sent=$(cat "$T/s/sent.log")"; fi
reset
rbrief g-111 "c-999 (claude), SPL-1"
msg 20261212T115900Z g-111 "$(line g-111)" "$M1" g-111/outbox >/dev/null
run
if [[ $(notes) == 1 ]] && grep -qF "branch=review/c-222-x task=$TASK" "$T/s/sent.log" && ! grep -qF "author=" "$T/s/sent.log"; then
  pass "12. bare author whose box is unknown omits author= and keeps branch= and task="
else fail "12. unknown box sent=$(cat "$T/s/sent.log")"; fi
reset
rbrief g-111 "c-222@boxa (claude), SPL-1"
msg 20261212T115900Z g-111 "$(line g-111)" "$M1" g-111/outbox >/dev/null
run
if [[ $(notes) == 1 ]] && grep -qF "author=c-222@boxa branch=review/c-222-x task=$TASK" "$T/s/sent.log"; then
  pass "12. author on another box (@boxa) includes author=c-222@boxa"
else fail "12. remote author sent=$(cat "$T/s/sent.log")"; fi
NT="review-c-123"
NT_UUID="$(python3 -c 'import sys,uuid; print(uuid.uuid5(uuid.NAMESPACE_URL,"spool-task:"+sys.argv[1]))' "$NT")"
OLD_TASK="$TASK"
TASK="$NT"; reset
msg 20261212T115900Z g-111 "$(line g-111)" "$M1" g-111/outbox >/dev/null
run
if [[ $(notes) == 1 ]] && grep -qF "author=c-222@boxb branch=review/c-222-x task=$NT" "$T/s/sent.log"; then
  pass "12. named task in reviewer outbox emits task=$NT"
else fail "12. named task sent=$(cat "$T/s/sent.log")"; fi
TASK="$NT_UUID"; reset
msg 20261212T115900Z g-111@boxc "$(line g-111 boxc)" "$M1" c-222/inbox >/dev/null
run RUN_PRE='_spl_review_go_brief() { echo "$SPOOL_ROOT/g-111/lifetime/brief.md"; }'
if [[ $(notes) == 1 ]] && grep -qF "author=c-222@boxb branch=review/c-222-x task=$NT_UUID" "$T/s/sent.log"; then
  pass "12. relayed uuid5 task in local author inbox emits task=$NT_UUID"
else fail "12. relayed named task sent=$(cat "$T/s/sent.log")"; fi
TASK="$OLD_TASK"

# --- 13. review depth short: a docs-only land request (SPL-8334) -------------
DLINE="docs-only: c-222@boxb $SHA review/c-222-docs"
M11=11000000-0000-4000-8000-000000000001
reset
msg 20261212T115900Z c-222 "$DLINE" "$M11" c-222/outbox >/dev/null
run REVIEW_DEPTH_DOCS=short; rc=$?
want="review-verified: $M11 $SHA line=ok author-brief=$(hash_of "$S/c-222/lifetime/brief.md")"
if (( rc == 0 )) && [[ $(notes) == 1 ]] && grep -qF -- "SEND --from c-001 --to c-002@boxa --kind note --task review-verify --body $want" "$T/s/sent.log" &&
  grep -qF 'Do: a small orc fix. Tests green.' "$T/s/sent.log" && [[ $(count "$VLOG" "^VERIFIED [^ ]* $M11 $SHA line=ok ") == 1 ]]; then
  pass "13. depth short: a docs-only request of an author here -> one note, line=ok, the lifetime brief hash and text"
else fail "13. short rc=$rc sent=$(cat "$T/s/sent.log") log=$(cat "$VLOG" 2>/dev/null) out=$(tail -3 "$T/out")"; fi
reset
msg 20261212T115900Z c-222 "$DLINE" "$M11" c-222/outbox >/dev/null
run; rc=$?
(( rc == 0 )) && [[ $(notes) == 0 && ! -s "$VLOG" ]] &&
  pass "13. RED CONTROL: depth full (today): the docs-only request is not read, nothing sent or written" ||
  fail "13. full rc=$rc sent=$(cat "$T/s/sent.log") log=$(cat "$VLOG" 2>/dev/null)"
ok13=1
for kv in "short:1" "full:0" "missing:0"; do
  reset
  if [[ "${kv%%:*}" == missing ]]; then printf 'env:\n  box: {}\n' >"$T/cnf.yaml"
  else printf 'env:\n  box:\n    review_depth:\n      docs_only: %s\n' "${kv%%:*}" >"$T/cnf.yaml"; fi
  msg 20261212T115900Z c-222 "$DLINE" "$M11" c-222/outbox >/dev/null
  run REVIEW_DEPTH_DOCS= REVIEW_DEPTH_CNF="$T/cnf.yaml"
  [[ $(notes) == "${kv#*:}" ]] || { ok13=0; fail "13. cnf docs_only ${kv%%:*}: notes=$(notes) (want ${kv#*:}) out=$(tail -3 "$T/out")"; }
done
(( ok13 )) && pass "13. the cnf key: short sends the note, full and a missing key send none"
reset
msg 20261212T115900Z c-222@boxc "docs-only: c-222@boxc $SHA review/c-222-docs" "$M11" c-444/inbox >/dev/null
run REVIEW_DEPTH_DOCS=short
[[ $(notes) == 0 && $(count "$VLOG" "^SKIP [^ ]* $M11 reviewer=- author=c-222@boxc") == 1 ]] &&
  pass "13. a docs-only author on another box: no note, one SKIP row" || fail "13. other box sent=$(cat "$T/s/sent.log") log=$(cat "$VLOG" 2>/dev/null)"
reset
msg 20261212T115900Z c-444 "$DLINE" "$M11" c-444/outbox >/dev/null
run REVIEW_DEPTH_DOCS=short
[[ $(notes) == 0 && ! -s "$VLOG" ]] && pass "13. a docs-only line sent by another agent than its author is not read" ||
  fail "13. foreign sender sent=$(cat "$T/s/sent.log")"
# R7 c-304 N1: the line names boxb, its sender c-222 is on boxc: the box of
# the sender decides, so boxb's c-222 brief is never sent
reset
msg 20261212T115900Z c-222@boxc "$DLINE" "$M11" c-444/inbox >/dev/null
run REVIEW_DEPTH_DOCS=short
[[ $(notes) == 0 && $(count "$VLOG" "^SKIP [^ ]* $M11 reviewer=- author=c-222@boxb") == 1 ]] &&
  pass "13. RED CONTROL: a docs-only line naming this box, sent from another box: no note, one SKIP row" ||
  fail "13. box mismatch sent=$(cat "$T/s/sent.log") log=$(cat "$VLOG" 2>/dev/null)"

# --- 14. one note per reviewer + sha + verdict (SPL-8831) ---------------------
CA=14000000-0000-4000-8000-00000000000a CO=14000000-0000-4000-8000-00000000000b CH=14000000-0000-4000-8000-00000000000c
copies() {
  msg 20261212T115900Z g-111 "$(line g-111)" "$CA" g-111/outbox result c-222 >/dev/null
  msg 20261212T115901Z g-111 "$(line g-111)" "$CO" g-111/outbox result c-001 >/dev/null
  msg 20261212T115902Z g-111 "$(line g-111)" "$CH" g-111/outbox result c-002@boxa >/dev/null
}
reset; copies
msg 20261212T115903Z g-111 "$(line g-111)" "$CA" c-222/inbox result c-222 >/dev/null
run; rc=$?
if (( rc == 0 )) && [[ $(notes) == 1 ]] && grep -qF "review-verified: $CH $SHA line=ok " "$T/s/sent.log" &&
  [[ $(count "$VLOG" "^VERIFIED [^ ]* $CH $SHA line=ok .* key=g-111@boxb:$SHA:PASS:[0-9a-f]* copy=holder$") == 1 &&
    $(count "$VLOG" "^VERIFIED [^ ]* \($CA\|$CO\) $SHA dup-of=$CH key=g-111@boxb:$SHA:PASS:[0-9a-f]*$") == 2 ]]; then
  pass "14. 3 copies of one verdict (author, c-001, holder): ONE note, naming the holder's copy; the others logged dup-of"
else fail "14. copies rc=$rc sent=$(grep -c . "$T/s/sent.log") log=$(cat "$VLOG" 2>/dev/null) out=$(tail -3 "$T/out")"; fi
run; [[ $(notes) == 1 && $(count "$VLOG") == 3 ]] && pass "14. the next run sends nothing more" || fail "14. resent: $(cat "$VLOG")"

reset; copies
run DRY_RUN=1
[[ $(notes) == 0 && ! -s "$VLOG" && $(count "$T/out" "^PLAN NOTE .*review-verified: $CH ") == 1 && $(count "$T/out" "^PLAN DUP msg ") == 2 ]] &&
  pass "14. dry run: one PLAN NOTE for the holder's copy, two PLAN DUP" || fail "14. dry out=$(cat "$T/out")"

reset; copies
run SEND_RC=1
[[ $(notes) == 1 && ! -s "$VLOG" ]] && grep -qF "review-verified: $CH " "$T/s/sent.log" &&
  pass "14. the holder copy's send failed: no other copy is sent that run, nothing logged" || fail "14. failed send sent=$(grep -c . "$T/s/sent.log") log=$(cat "$VLOG" 2>/dev/null)"
run; [[ $(notes) == 2 && $(count "$VLOG" " copy=holder$") == 1 && $(count "$VLOG" " dup-of=$CH ") == 2 ]] &&
  pass "14. the next run sends the holder's copy once" || fail "14. retry log=$(cat "$VLOG")"

reset
rbrief g-112 "c-222@boxb (claude), SPL-1"
rlog g-112 "bash csi-spl-orc/src/bash/tests/foo.tst.sh"
msg 20261212T115900Z g-111 "$(line g-111)" "$CA" g-111/outbox result c-002@boxa >/dev/null
msg 20261212T115901Z g-112 "$(line g-112)" "$CO" g-112/outbox result c-002@boxa >/dev/null
run
[[ $(notes) == 2 ]] && grep -qF "review-verified: $CA " "$T/s/sent.log" && grep -qF "review-verified: $CO " "$T/s/sent.log" &&
  pass "14. two reviewers on one sha: two notes" || fail "14. two reviewers sent=$(grep -c . "$T/s/sent.log") log=$(cat "$VLOG" 2>/dev/null)"

reset
msg 20261212T115800Z g-111 "$(line g-111 boxb FAIL)" "$CA" g-111/outbox result c-002@boxa >/dev/null
msg 20261212T115900Z g-111 "$(line g-111)" "$CH" g-111/outbox result c-002@boxa >/dev/null
run; n1=$(notes)
echo b >"$T/repo/b.txt" && "${G[@]}" -C "$T/repo" add b.txt && "${G[@]}" -C "$T/repo" commit -qm round2
SHA1="$SHA"; SHA=$("${G[@]}" -C "$T/repo" rev-parse HEAD)
msg 20261212T115930Z g-111 "$(line g-111)" "$CO" g-111/outbox result c-002@boxa >/dev/null
run
[[ "$n1" == 1 && $(notes) == 2 ]] && grep -qF "review-verified: $CH $SHA1 " "$T/s/sent.log" && grep -qF "review-verified: $CO $SHA " "$T/s/sent.log" &&
  pass "14. one reviewer: a FAIL then a PASS -> 1 note (a FAIL is not verified); a PASS on the next round's sha -> a 2nd note" ||
  fail "14. rounds n1=$n1 sent=$(grep -c . "$T/s/sent.log") log=$(cat "$VLOG" 2>/dev/null)"
"${G[@]}" -C "$T/repo" reset -q --hard HEAD~1; SHA="$SHA1"

reset
msg 20261212T115900Z g-111 "$(line g-111)" "$CA" g-111/outbox result c-222 >/dev/null
run; n1=$(notes)
msg 20261212T115902Z g-111 "$(line g-111)" "$CH" g-111/outbox result c-002@boxa >/dev/null
run; n2=$(notes)
msg 20261212T115904Z g-111 "$(line g-111)" "$CO" g-111/outbox result c-001 >/dev/null
run
[[ "$n1" == 1 && "$n2" == 2 && $(notes) == 2 ]] && grep -qF "review-verified: $CH " "$T/s/sent.log" &&
  [[ $(count "$VLOG" "^VERIFIED [^ ]* $CO $SHA dup-of=$CH ") == 1 ]] &&
  pass "14. across runs: the author copy noted first, the holder's copy later gets its own note, a later copy none" ||
  fail "14. across runs n1=$n1 n2=$n2 log=$(cat "$VLOG" 2>/dev/null)"

# a corrected line of the same verdict is no copy (SPL-10357): the key's last field is the line's sha256
fixed() { line g-111 | sed 's/1 PASS 0 failures/2 PASS 0 failures/'; }
lsha() { sha256sum | cut -d' ' -f1; }
reset
msg 20261212T115800Z g-111 "$(line g-111)" "$CA" g-111/outbox result c-002@boxa >/dev/null
run; n1=$(notes)
printf 'c-003@boxa %s\n' "$(date +%s)" >"$S/dispatch/lease"
msg 20261212T115900Z g-111 "$(fixed)" "$CH" g-111/outbox result c-002@boxa >/dev/null
run SEND_RC=1; n2=$(notes); l2=$(count "$VLOG")
run; run
[[ "$n1 $n2 $l2 $(notes)" == "1 2 1 3" ]] && grep -qF -- "--to c-003@boxa --kind note --task review-verify --body review-verified: $CH " "$T/s/sent.log" &&
  [[ "$(sed -n 2p "$T/s/sent.log.body")" == "review-line-sha256: $(fixed | lsha)" && $(count "$VLOG" " key=g-111@boxb:$SHA:PASS:$(fixed | lsha) copy=other$") == 1 ]] &&
  pass "14. SPL-10357: the lease moved, then a corrected line to the old seat: its own note to the new holder, a failed send tried again" ||
  fail "14. corrected, lease moved n1=$n1 n2=$n2 l2=$l2 notes=$(notes) log=$(cat "$VLOG" 2>/dev/null)"

reset
msg 20261212T115800Z g-111 "$(line g-111)" "$CA" g-111/outbox result c-222 >/dev/null
msg 20261212T115900Z g-111 "$(fixed)" "$CO" g-111/outbox result c-001 >/dev/null
msg 20261212T115901Z g-111 "$(fixed)" "$CH" g-111/outbox result c-222 >/dev/null
msg 20261212T115902Z g-111 "$(line g-111 boxb FAIL)" "$M1" g-111/outbox result c-222 >/dev/null
run
[[ $(notes) == 2 && $(count "$VLOG") == 3 && $(count "$VLOG" " $CH $SHA dup-of=$CO ") == 1 ]] && grep -qF "review-verified: $CA " "$T/s/sent.log" &&
  pass "14. SPL-10357: two lines, none to the holder: two notes; an identical copy of the second: dup; a FAIL: not read" ||
  fail "14. corrected, one run notes=$(notes) log=$(cat "$VLOG" 2>/dev/null)"

reset
echo "VERIFIED 2026-12-12T11:58:30Z $CA $SHA line=ok author-brief=none to=c-002@boxa key=g-111@boxb:$SHA:PASS copy=holder" >"$VLOG"
msg 20261212T115900Z g-111 "$(fixed)" "$CO" g-111/outbox result c-001 >/dev/null
run
[[ $(notes) == 0 && $(count "$VLOG" " $CO $SHA dup-of=$CA ") == 1 ]] && pass "14. SPL-10357: a log row without the line's sha256 covers every line of its verdict, as before" ||
  fail "14. old row notes=$(notes) log=$(cat "$VLOG" 2>/dev/null)"

# review-go's reader takes the note of the holder's copy, and of a copy with the same review line (SPL-9193)
reset; copies
run
mkdir -p "$S/c-002/inbox"
python3 -c 'import json,sys; print(json.dumps({"body":open(sys.argv[1]).read(),"files":[],"from":"c-001@boxb","kind":"note",
  "msg_id":"14000000-0000-4000-8000-0000000000ff","task_id":"review-verify","to":"c-002","ts":"2026-12-12T11:59:30Z","v":1}))' \
  "$T/s/sent.log.body" >"$S/c-002/inbox/20261212T115930Z--c-001--rv.json"
# shellcheck disable=SC2016 # the script is single-quoted on purpose
vn() { env PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$S" REVIEW_GO_NOW="$NOW" bash -c '
  do_log() { :; }
  load_orc
  _spl_review_go_vnote c-002 "$1" "$2" boxb "$3" "${4:-}" && echo "VN $VN_FROM $VN_LINE $VN_BRIEF $VN_AUTHOR"' _ "$@" 2>/dev/null; }
out_h=$(vn "$CH" "$SHA" "$TASK"); out_a=$(vn "$CA" "$SHA" "$TASK")
[[ "$out_h" == "VN c-001@boxb ok ok c-222@boxb" && -z "$out_a" ]] &&
  pass "14. review-go's note reader takes the note for the holder's copy (line=ok, brief ok, author), none for a copy it never received" ||
  fail "14. vnote holder='$out_h' author-copy='$out_a'"

out_a=$(vn "$CA" "$SHA" "$TASK" "$(line g-111)")
out_d=$(vn "$CA" "$SHA" "$TASK" "$(line g-111 | sed 's/1 PASS 0 failures/2 PASS 0 failures/')")
[[ "$out_a" == "$out_h" && -n "$out_a" && -z "$out_d" ]] &&
  pass "14. RED CONTROL SPL-9193: the note as sent covers the author's copy by its review line; a copy whose line differs is not covered" ||
  fail "14. copy by line same='$out_a' differing='$out_d'"
reset; rlog g-111 "git status"; copies
run
grep -q '^review-verified: .* line=rc[1-9]' "$T/s/sent.log.body" && [[ "$(sed -n 2p "$T/s/sent.log.body")" == "review-line-sha256: $(line g-111 | sha256sum | cut -d' ' -f1)" ]] &&
  pass "14. a failed line check: line=rc<n> on the first line, the review line's sha256 on the second" || fail "14. rc body=$(head -3 "$T/s/sent.log.body")"

# --- 15. the id used again ----------------------------------------------------
for c in retired live; do
  reset
  printf '# Placed brief of another author\n' >"$S/dispatch/briefs/c-333-y.md"
  msg 20261212T115900Z g-111 "$(line g-111)" "$M1" g-111/outbox >/dev/null
  msg 20261212T115900Z g-111 "$(line g-111)" "$M1" c-222/inbox >/dev/null
  retire g-111
  rbrief g-111 "c-333@boxb (claude), SPL-2" "Author brief: \`$S/dispatch/briefs/c-333-y.md\`"
  [[ "$c" == live ]] || retire g-111 g-111.20261212T115930Z
  run
  if [[ $(notes) == 1 ]] && grep -qF "line=ok author-brief=$(hash_of "$S/c-222/lifetime/brief.md")" "$T/s/sent.log"; then
    pass "15. the id used again, the newer seat $c: the brief of the generation that sent the PASS"
  else fail "15. newer seat $c: sent=$(cut -c1-300 "$T/s/sent.log") out=$(tail -3 "$T/out" | cut -c1-300)"; fi
done

# --- 16. the repo of the sha ---------------------------------------------------
printf 'env:\n  box:\n    landed_repos:\n      - name: gone\n        src_dir: %s\n      - name: second\n        src_dir: %s\n        trunk: master\n' \
  "$T/no-such-clone" "$T/repo" >"$T/landed.yaml"
for c in row none; do
  reset
  msg 20261212T115900Z g-111 "$(line g-111)" "$M1" g-111/outbox >/dev/null
  cnf="$T/landed.yaml"; [[ "$c" == row ]] || cnf=/dev/null
  run REVIEW_LINE_REPO= LANE_LANDED_CNF="$cnf"
  first="$(sed -n 1p "$T/s/sent.log.body" 2>/dev/null)" third="$(sed -n 3p "$T/s/sent.log.body" 2>/dev/null)"
  if [[ "$c" == row && $(notes) == 1 && "$first" == "review-verified: $M1 $SHA line=ok "* && "$third" != line-reason:* ]]; then
    pass "16. the sha in a second repo of the landed rows (a missing clone before it): line=ok"
  elif [[ "$c" == none && $(notes) == 1 && "$first" == "review-verified: $M1 $SHA line=rc1 "* &&
    "$third" == "line-reason: the sha is in no repository known on this box (boxb): not a wrong line" ]] && ! grep -q 'second\|gone' "$T/s/sent.log.body"; then
    pass "16. RED CONTROL the sha in no repo known here: line=rc1, its own line-reason, no repo named"
  else fail "16. $c: body=$(head -3 "$T/s/sent.log.body" 2>/dev/null | cut -c1-200) out=$(tail -3 "$T/out" | cut -c1-300)"; fi
done

# --- 17. the cost, counted in processes, never seconds (SPL-10288) --------------
[[ ! -s "$MISSING" ]] && pass "17. no function is missing from RV_RUN" || fail "17. add the run file of: $(sort -u "$MISSING" | xargs)"
# most run files fork dirname at load: a shim counts the starts of one run that sends one note
mkdir -p "$T/shim"
printf '#!/bin/sh\necho dirname >>"%s/starts"\nexec "%s" "$@"\n' "$T" "$(command -v dirname)" >"$T/shim/dirname"; chmod +x "$T/shim/dirname"
cost() {
  reset; : >"$T/starts"
  msg 20261212T115900Z g-111 "$(line g-111)" "$M1" g-111/outbox >/dev/null
  run PATH="$T/shim:$PATH" "$@"; n=$(count "$T/starts")
}
cost; [[ $(notes) == 1 ]] && (( n <= 10 )) && pass "17. one run starts $n dirname (at most 10)" ||
  fail "17. notes=$(notes), $n dirname (at most 10): are all run files loaded again? out=$(tail -3 "$T/out")"
cost RV_RUN=; [[ $(notes) == 1 ]] && (( n > 10 )) && pass "17. CONTROL: every run file loaded -> $n dirname (red)" ||
  fail "17. CONTROL notes=$(notes), $n dirname: out=$(tail -3 "$T/out")"

echo "spl-review-verify: ${fails} failure(s)"
[ "$fails" -eq 0 ]
