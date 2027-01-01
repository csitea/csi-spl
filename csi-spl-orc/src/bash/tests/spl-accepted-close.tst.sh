#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_accepted_close (spec 157 Rule 2, row B5, SPL-4102) sends a
#          lane its ACCEPTED only when its reviewed work, and nothing else,
#          landed. A sandbox: a temp bare origin, the lane's clone (its
#          registry.tsv worktree), another clone that moves master, its own
#          SPOOL_ROOT (lease, lease.conf, the holder's archive, automation.log)
#          and REAL do_spl_push_master runs that write pushes.log. The review
#          line is re-checked by the REAL do_spl_review_line_check on a fake
#          journal. Stubs: gh, the sender, do_check_lane_served (network) and
#          _spl_review_go_row (row B4's author lookup, tested by B4). No
#          network, no hub, no live spool.
#   Red controls (spec 157 Rule 2 section 6), each: that exit code, no ACCEPTED:
#     1. an empty reviewed + landed commit -> 1
#     2. a 2-commit review, 1 commit landed -> 2
#     3. two real pushes: push 1 an unreviewed fixup, then the review, push 2
#        the reviewed commit; pushes.log holds both ranges -> 3
#     4. a PASS row whose journal lacks the run (and one whose sha differs
#        from the message) -> 4
#     5. the reviewed commit landed with a changed code line -> 5
#     6. no PASS row -> 6
#     7. a failed workflow -> 7; the holder is told once, not every run
#   Green:
#     8. 2 reviewed commits rebased over another lane's context change ->
#        rc 0, ACCEPTED (auto, spec 157 rule 2, automation.log <msg>): on
#        master <landed>, from the holder, kind result, on the row's task;
#        an audit note; one accepted line; the next run sends nothing
#   Defers and guards:
#     9. CI running, deploy lag -> 8, nothing sent; a cancelled run with a
#        newer master success -> 0; a missing issue key -> 9
#    10. the lease on another machine, or stale -> rc 0, nothing judged;
#        the dry run prints PLAN and sends nothing
#    11. the install cron: dry run, one exact line, idempotent, check, remove
#   Land train ranges (spec 206 R12, SPL-8287):
#    12. a train range that holds a neighbour lane's commit, which that
#        lane's own PASS reviewed -> rc 0, ACCEPTED; red controls: the
#        neighbour's commit reviewed by no PASS, a neighbour PASS whose
#        journal fails, an unreviewed commit of the lane that the
#        neighbour's (whole-train) range also holds, and the neighbour's
#        PASS on that commit while no range of the neighbour holds it
#        (above its range or below its base), a later neighbour PASS
#        (round 2) above the whole train, and the lane's OWN PASS on
#        another task -> each rc 3; green: the neighbour's older round
#        still covers its commit, and a neighbour commit with no SPL key
#        is not the lane's check 9
#    13. a train lane under the top (its landed sha has no CI run of its
#        own): CI is read on the train's pushed top through the recorded
#        ranges -> rc 0; the top red -> rc 7; no next range -> DEFER rc 8
#   Start watermark (SPL-8423):
#    14. a run over all lanes on a box with no since file and only old
#        reviews (one landed, one of a lane with no worktree) sends 0
#        messages, logs no refusal and writes the watermark; a second run
#        too; a review after the watermark is judged as before -> ACCEPTED,
#        the old row of the lane with no worktree stays skipped
#   A takeover's original lane (SPL-8307):
#    15. the author's brief says `Takeover-Of: c-595@boxa` and c-595 has a
#        registry.tsv row -> the same ACCEPTED goes to c-595 too, once, on
#        the task of c-595's own brief, after the author and the reviewer;
#        the log line and the audit note name it (RED on origin/master
#        before SPL-8307: 2 ACCEPTED, none to c-595). CONTROLS: no link ->
#        2 sends, the log line unchanged; c-595 gone (no registry row) ->
#        rc 0, no send to it, takeover_rc=gone; c-595 on another box ->
#        sent to c-595@boxb; the dry run plans it and sends nothing
#   The close of an accepted seat (SPL-9987), the lease on ANOTHER box:
#    16. ACCEPTED at t: no close at t+179 s, exactly one at t+180 s (RED on
#        origin/master: none), none in a second run. Each of these is no
#        close and one line: an unpushed commit, an uncommitted file, an
#        unreadable worktree, a newer note of the holder, a newer REJECT, a
#        role seat, a standing seat, a retire that failed (never tried twice).
#        No close, silent: an ACCEPTED of another sender whose text names a
#        dispatch seat, one not first in the text, one older than the seat (a
#        reused id), a stale lease; the dry run only plans
#    17. an author that left before the accept step: nothing sent, no refusal
#    18. the cron script: off by default, on by box.env, a bad switch is named
#    20. the cost, counted in processes (SPL-10288): one push and one action run
#        load only the run files in IN_ORC_RUN, and none they need is missing.
#        CONTROL: every run file loaded (RED)
#   ACCEPT_FUNC points the test at another copy of the action: the red
#   controls run it against a mutant (see the commit that added this file).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
unset AGENT_ID
FUNC="${ACCEPT_FUNC:-$PROJ_ROOT/src/bash/run/spl-accepted-close.func.sh}"
# Only the run files the action and do_spl_push_master reach: all 969 files cost
# about 0.45 s in each of 112 shells (SPL-10288). IN_ORC_RUN="" = every run file.
# A function none of them has is written to $MISSING (case 20).
export IN_ORC_RUN="spl-accepted-close spl-accepted-close-install-cron spl-push-master spl-review-line-check spl-review-go
  spl-dispatch-lease spl-done-claim-check spl-lane-end-post spl-desk-install-service" MISSING="$T/missing"
command_not_found_handle() { [[ "$1" != @(_spl|spl|spool|do)_* ]] || echo "$1" >>"$MISSING"; return 127; }
export -f command_not_found_handle
# $LOAD, sourced by the shells below: the libs, then $IN_ORC_RUN (all when empty)
export LOAD="$T/load.sh"
cat >"$LOAD" <<'EOF'
for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh; do source "$f"; done
if [ -z "$IN_ORC_RUN" ]; then for f in "$PROJ_PATH"/src/bash/run/*.func.sh; do source "$f"; done
else for f in $IN_ORC_RUN; do source "$PROJ_PATH/src/bash/run/$f.func.sh" || exit 3; done; fi
EOF

B="$T/origin.git" L="$T/wt/c-901" O="$T/other" SP="$T/spool"
EM=lane@example.com TASK=dispatch-b5test
G=(-c user.name=lane -c "user.email=$EM" -c init.defaultBranch=master -c advice.detachedHead=false)
LOG="$SP/dispatch/automation.log"
mkdir -p "$T/nohooks"
# shellcheck disable=SC2016 # the stubs expand their own args at run time
printf '#!/bin/sh\necho "SEND $*" >>"$SEND_LOG"\n' >"$T/send.sh"
# the gh stub: `run list --commit <sha>` prints $T/gh.runs.<sha> when it
# exists (a per-commit answer), else $T/gh.runs; `--workflow` $T/gh.succ
cat >"$T/gh" <<'EOF'
#!/bin/sh
case "$*" in *--workflow*) cat "$GH_DIR/gh.succ" 2>/dev/null; exit 0 ;; esac
c=""; p=""; for a in "$@"; do [ "$p" = --commit ] && c="$a"; p="$a"; done
if [ -n "$c" ] && [ -f "$GH_DIR/gh.runs.$c" ]; then cat "$GH_DIR/gh.runs.$c"; else cat "$GH_DIR/gh.runs"; fi
EOF
chmod +x "$T/gh"
GREEN='[{"workflowName":"10 ci","status":"completed","conclusion":"success"},{"workflowName":"20 hub","status":"completed","conclusion":"skipped"}]'

# fresh: new origin, lane clone, other clone, spool (lease held here by c-002)
fresh() {
  rm -rf "$B" "$T/wt" "$O" "$SP" "$T"/gh.runs.* && mkdir -p "$T/wt" "$SP/dispatch" "$SP/c-002/archive" "$SP/c-901/lifetime/push-master" "$SP/g-901/lifetime"
  git "${G[@]}" init -q --bare "$B"
  git "${G[@]}" clone -q "$B" "$L" 2>/dev/null
  seq 1 12 >"$L/f.txt"
  git -C "$L" add f.txt && git -C "$L" "${G[@]}" commit -qm base && git -C "$L" push -q origin HEAD:master
  git -C "$L" switch -q -c c-901-b5test
  git "${G[@]}" clone -q "$B" "$O"
  for r in "$L" "$O"; do git -C "$r" config user.name lane; git -C "$r" config user.email "$EM"; git -C "$r" config core.hooksPath "$T/nohooks"; done
  printf 'c-002@boxa %s\n' "$(date +%s)" >"$SP/dispatch/lease"
  printf 'LEASE_ORCH=c-001\nLEASE_MACHINE=boxa\n' >"$SP/dispatch/lease.conf"
  printf 'c-901\tclaude\t%%1\t%s\t20261028T000000Z\ng-901\tgrok\t%%2\t%s/g\t20261028T000000Z\n' "$L" "$T" >"$SP/registry.tsv"
  printf '%s\n' "$GREEN" >"$T/gh.runs"; : >"$T/gh.succ"; : >"$T/sends.log"
  printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"bash spl-x.tst.sh"}}]}}' >"$T/journal.jsonl"
  printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"git log -1"}}]}}' >"$T/journal-empty.jsonl"
}
# lc <line no> <text> <subject>: the lane edits one line of f.txt and commits
lc() { sed -i "$1s/.*/$2/" "$L/f.txt"; git -C "$L" add f.txt && git -C "$L" "${G[@]}" commit -qm "$3"; }
# other <line no> <text>: another lane moves master (the lane's rebase makes new shas)
other() { sed -i "$1s/.*/$2/" "$O/f.txt"; git -C "$O" add f.txt && git -C "$O" "${G[@]}" commit -qm "other lane" && git -C "$O" pull -q --rebase origin master && git -C "$O" push -q origin HEAD:master; }
# review <msg id> [journal] [row sha]: the review of the lane's HEAD: review/b5test
# on origin, the reviewer's message in the holder's archive, the brief, a PASS row
review() {
  local msg="$1" j="${2:-$T/journal.jsonl}" sha
  sha="$(git -C "$L" rev-parse HEAD)"; RSHA="$sha"
  git -C "$L" push -q origin HEAD:refs/heads/review/b5test
  python3 -c 'import json,sys; print(json.dumps({"v":1,"msg_id":sys.argv[1],"task_id":sys.argv[2],"from":"g-901","to":"c-002","kind":"result","ts":"2026-10-28T12:00:00Z",
    "body":"review done\nreview: g-901@boxa grok PASS "+sys.argv[3]+" ran: bash spl-x.tst.sh | read: 1 PASS | log: g-901@boxa:"+sys.argv[4]}))' \
    "$msg" "$TASK" "$sha" "$j" >"$SP/c-002/archive/20261028T120000Z--g-901--${msg:0:8}.json"
  printf '| author | task | sha |\n|---|---|---|\n| c-901@boxa (claude) | %s | %s |\n' "$TASK" "${sha:0:12}" >"$SP/g-901/lifetime/brief.md"
  printf 'PASS %s %s %s c-901 g-901 %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$msg" "$TASK" "${3:-$sha}" >>"$LOG"
}
# push: a REAL do_spl_push_master of the lane, polled to its verdict
push() {
  local out
  SNIPPET='do_spl_push_master' in_orc PUSH_WORKTREE="$L" PUSH_STATE_DIR="$SP/c-901/lifetime/push-master" FETCH_FRESH_MAX_AGE=0 SPOOL_ROOT="$SP" >/dev/null 2>&1
  for _ in $(seq 1 60); do
    out="$(SNIPPET='do_spl_push_master' in_orc PUSH_CMD=status PUSH_WORKTREE="$L" PUSH_STATE_DIR="$SP/c-901/lifetime/push-master" SPOOL_ROOT="$SP" 2>&1)"
    [[ "$out" == PUSHED* ]] && return 0
    [[ "$out" == RUNNING* ]] || { echo "push: $out"; return 1; }
    sleep 0.5
  done
  echo "push: TIMEOUT $out"; return 1
}
# acc [VAR=value]...: the action in a fresh bash; output in $T/out, rc returned
acc() {
  # shellcheck disable=SC2016 # the script is single-quoted on purpose
  env PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" SPOOL_ROOT="$SP" ACCEPT_SEND="$T/send.sh" SEND_LOG="$T/sends.log" \
    ACCEPT_GH="$T/gh" GH_DIR="$T" REVIEW_LINE_BOX=boxa FETCH_FRESH_MAX_AGE=0 DRY_RUN=0 ACCEPT_AUTHOR=c-901 "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    do_require_bin() { return 0; }
    source "$LOAD"
    source "$0" || { echo "FATAL cannot source $0"; exit 97; }
    do_check_lane_served() { echo "SERVED $BASE..$SHA" >>"$SEND_LOG.served"; echo "PASS dev=n/a prd=n/a"; return "${SERVED_RC:-0}"; }
    _spl_review_go_row() { local a; a="$(grep -F "${2:0:12}" "$1" | grep -oE "[acgmq]-[0-9]{3}" | sed -n 1p)"; [[ -n "$a" ]] && printf "%s\tboxa\tb\t%s\n" "$a" "$3"; }
    do_spl_accepted_close' "$FUNC" >"$T/out" 2>&1
}
# the ACCEPTED results sent (an audit or refusal note quotes the word too)
accepted() { grep -c -- '--kind result .*--body ACCEPTED' "$T/sends.log" 2>/dev/null; }
# red <n> <label> <want rc> <rc>: a red control's verdict: that rc, no ACCEPTED sent
red() {
  if (( $4 == $3 )) && [[ "$(accepted)" == 0 ]] && grep -q '^REFUSED: ' "$T/out"; then
    pass "$1. RED CONTROL $2 -> rc $3, no ACCEPTED: $(grep -m 1 '^REFUSED: ' "$T/out")"
  else fail "$1. $2: rc=$4 (want $3) sends=$(cat "$T/sends.log") out=$(tail -4 "$T/out")"; fi
}
M1=11111111-0000-4000-8000-000000000001 M2=22222222-0000-4000-8000-000000000002

# --- 1. RED CONTROL: an empty commit -------------------------------------------------------
fresh
git -C "$L" "${G[@]}" commit -q --allow-empty -m "feat(orc, SPL-1): empty"
review "$M1"; push || fail "1. push"
acc; red 1 "an empty reviewed + landed commit" 1 $?
grep -q " accepted-close $M1 action=refused rc=1 " "$LOG" && pass "1. the refusal is logged in automation.log" || fail "1. log: $(cat "$LOG")"

# --- 2. RED CONTROL: a partial landing ------------------------------------------------------
fresh
lc 3 alpha "feat(orc, SPL-1): alpha"; lc 9 beta "feat(orc, SPL-1): beta"
review "$M1"
git -C "$L" reset -q --hard HEAD~1
push || fail "2. push"
acc; red 2 "a 2-commit review with 1 commit landed" 2 $?

# --- 3. RED CONTROL: an unreviewed commit in push 1 of 2 real pushes --------------------------
fresh
lc 3 fixup "fix(orc, SPL-1): unreviewed fixup"
push || fail "3. push 1"
sleep 1; lc 9 reviewed "feat(orc, SPL-1): reviewed"; review "$M1"; sleep 1
push || fail "3. push 2"
[[ $(grep -cE '^20[0-9-]+T[0-9:]+Z [0-9a-f]{40}\.\.[0-9a-f]{40}$' "$SP/c-901/lifetime/push-master/pushes.log") == 2 ]] &&
  pass "3. do_spl_push_master appended both pushed ranges to pushes.log" || fail "3. pushes.log: $(cat "$SP/c-901/lifetime/push-master/pushes.log")"
acc; red 3 "an unreviewed fixup in push 1, the reviewed commit in push 2" 3 $?
grep -q 'unreviewed extra commit landed on master' "$T/out" && pass "3. it names the unreviewed extra commit" || fail "3. out: $(cat "$T/out")"

# --- 4. RED CONTROL: a forged PASS row ------------------------------------------------------
fresh
lc 3 alpha "feat(orc, SPL-1): alpha"
review "$M1" "$T/journal-empty.jsonl"; push || fail "4. push"
acc; red 4 "a PASS row whose reviewer journal never ran the test" 4 $?
fresh
lc 3 alpha "feat(orc, SPL-1): alpha"
review "$M1" "$T/journal.jsonl" "$(printf 'f%.0s' {1..40})"; push || fail "4b. push"
acc; red 4 "a PASS row whose sha is not the review message's" 4 $?

# --- 5. RED CONTROL: the rebase changed a code line ------------------------------------------
fresh
lc 6 alpha "feat(orc, SPL-1): alpha"
review "$M1"
sed -i '6s/.*/alpha-changed/' "$L/f.txt"; git -C "$L" add f.txt && git -C "$L" "${G[@]}" commit -q --amend --no-edit
push || fail "5. push"
acc; red 5 "the reviewed commit landed with a changed code line" 5 $?

# --- 6. RED CONTROL: no PASS row --------------------------------------------------------------
fresh
lc 3 alpha "feat(orc, SPL-1): alpha"; push || fail "6. push"
acc; red 6 "no PASS row in automation.log" 6 $?

# --- 7. RED CONTROL: CI red -------------------------------------------------------------------
fresh
lc 3 alpha "feat(orc, SPL-1): alpha"; review "$M1"; push || fail "7. push"
printf '%s\n' '[{"workflowName":"10 ci","status":"completed","conclusion":"failure"}]' >"$T/gh.runs"
acc; red 7 "a failed workflow" 7 $?
acc
[[ $(grep -c 'SEND .*--to c-002 --kind note' "$T/sends.log") == 1 && $(grep -c " accepted-close $M1 action=refused rc=7 " "$LOG") == 1 ]] &&
  pass "7. the holder is told once, not on every run" || fail "7. sends=$(cat "$T/sends.log")"

# --- 8. GREEN: a clean rebased landing --------------------------------------------------------
fresh
lc 6 alpha "feat(orc, SPL-1): alpha"; lc 10 beta "feat(orc, SPL-1): beta"
review "$M1"
other 4 other-lane
push || fail "8. push"
landed="$(git --git-dir="$B" rev-parse master)"
acc; rc=$?
want="SEND --from c-002 --to c-901 --kind result --task $TASK --body ACCEPTED (auto, spec 157 rule 2, automation.log $M1): on master $landed"
if (( rc == 0 )) && [[ "$(accepted)" == 2 ]] && grep -qxF "$want" "$T/sends.log" && [[ "$landed" != "$RSHA" ]]; then
  pass "8. GREEN: rc 0, the holder sends ACCEPTED (auto, spec 157 rule 2, automation.log <msg>): on master <landed> (rebased: $landed != reviewed $RSHA)"
else fail "8. rc=$rc sends=$(cat "$T/sends.log") out=$(tail -5 "$T/out")"; fi
# SPL-8240: the reviewer waits on the same ACCEPTED; the author's send stays first
if grep -qxF "${want/--to c-901/--to g-901}" "$T/sends.log" && [[ "$(grep -n -- '--kind result' "$T/sends.log" | cut -d: -f1 | paste -sd,)" == 1,2 ]] &&
  [[ "$(grep -m 1 -- '--kind result' "$T/sends.log")" == *"--to c-901 "* ]]; then
  pass "8. the reviewer g-901 gets the same ACCEPTED on the task, after the author"
else fail "8. reviewer ACCEPTED: $(cat "$T/sends.log")"; fi
grep -q -- "--from c-001 --to c-002 --kind note --task $TASK --body accepted-close audit (spec 157 rule 2): .* msg $M1, task $TASK, author c-901, reviewer g-901, reviewed $RSHA, landed $landed" "$T/sends.log" &&
  pass "8. the holder gets the audit note (msg, task, author, reviewer, both shas)" || fail "8. audit: $(cat "$T/sends.log")"
grep -qE "^20[0-9-]+T[0-9:]+Z accepted-close $M1 action=accepted actor=c-002 task=$TASK author=c-901 reviewer=g-901 reviewed=$RSHA landed=$landed ranges=[0-9a-f]{40}\.\.$landed send_rc=0 reviewer_rc=0 audit_rc=0$" "$LOG" &&
  pass "8. one accepted line in automation.log" || fail "8. log: $(cat "$LOG")"
acc
[[ "$(accepted)" == 2 ]] && pass "8. the next run sends nothing again" || fail "8. resent: $(cat "$T/sends.log")"

# --- 9. defers and the issue key --------------------------------------------------------------
fresh
lc 3 alpha "feat(orc, SPL-1): alpha"; review "$M1"; push || fail "9. push"
printf '%s\n' '[{"workflowName":"10 ci","status":"in_progress","conclusion":""}]' >"$T/gh.runs"
acc; rc=$?
(( rc == 8 )) && [[ "$(accepted)" == 0 && ! -s "$T/sends.log" ]] && grep -q 'DEFER .*CI not finished' "$T/out" && pass "9. CI running -> DEFER rc 8, nothing sent" || fail "9. running rc=$rc $(tail -3 "$T/out")"
printf '%s\n' "$GREEN" >"$T/gh.runs"
acc SERVED_RC=3; rc=$?
(( rc == 8 )) && [[ "$(accepted)" == 0 ]] && grep -q 'DEFER .*deploy lag' "$T/out" && pass "9. a lagging deploy -> DEFER rc 8" || fail "9. lag rc=$rc $(tail -3 "$T/out")"
printf '%s\n' '[{"workflowName":"10 ci","status":"completed","conclusion":"cancelled"}]' >"$T/gh.runs"
acc; rc=$?
(( rc == 8 )) && [[ "$(accepted)" == 0 ]] && pass "9. a cancelled run with no newer success -> DEFER rc 8" || fail "9. cancelled rc=$rc $(tail -3 "$T/out")"
other 11 later; git --git-dir="$B" rev-parse master >"$T/gh.succ"
acc; rc=$?
(( rc == 0 )) && [[ "$(accepted)" == 2 ]] && pass "9. a cancelled run superseded by a newer master success -> rc 0, ACCEPTED" || fail "9. superseded rc=$rc $(tail -3 "$T/out")"
fresh
lc 3 alpha "feat(orc): no key"; review "$M2"; push || fail "9b. push"
acc; red 9 "a landed commit without an issue key" 9 $?

# --- 10. the lease and the dry run ------------------------------------------------------------
fresh
lc 3 alpha "feat(orc, SPL-1): alpha"; review "$M1"; push || fail "10. push"
printf 'c-002@boxb %s\n' "$(date +%s)" >"$SP/dispatch/lease"
acc; rc=$?
(( rc == 0 )) && [[ ! -s "$T/sends.log" ]] && grep -q 'on another machine' "$T/out" && pass "10. the lease held on another machine -> rc 0, nothing judged" || fail "10. remote rc=$rc $(cat "$T/out")"
printf 'c-002@boxa %s\n' "$(( $(date +%s) - 999 ))" >"$SP/dispatch/lease"
acc; rc=$?
(( rc == 0 )) && [[ ! -s "$T/sends.log" ]] && grep -q 'no live dispatch lease holder' "$T/out" && pass "10. a stale lease -> rc 0, nothing judged" || fail "10. stale rc=$rc $(cat "$T/out")"
printf 'c-002@boxa %s\n' "$(date +%s)" >"$SP/dispatch/lease"
cp "$LOG" "$T/log.before"
acc DRY_RUN=1; rc=$?
(( rc == 0 )) && [[ ! -s "$T/sends.log" ]] && cmp -s "$LOG" "$T/log.before" && grep -q '^PLAN c-002 -> c-901 .*ACCEPTED (auto' "$T/out" &&
  pass "10. the dry run prints PLAN, sends and logs nothing" || fail "10. dry rc=$rc $(cat "$T/out")"

# --- 11. the install cron -----------------------------------------------------------------------
mkdir -p "$T/bin"
cat >"$T/bin/crontab" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = -l ]; then cat "$FAKE_CRONTAB" 2>/dev/null; exit 0; fi
cp "$1" "$FAKE_CRONTAB"
EOF
chmod +x "$T/bin/crontab"
SRC="$T/shared"; mkdir -p "$SRC/csi-spl-orc"; printf '#!/bin/sh\n' >"$SRC/csi-spl-orc/run"; chmod +x "$SRC/csi-spl-orc/run"
printf '*/3 * * * * other job # csi-spl:desk-reconcile\n* * * * * x # csi-spl:accepted-close-not-this\n' >"$T/crontab"
cron() {
  # shellcheck disable=SC2016 # the script is single-quoted on purpose
  env PATH="$T/bin:$PATH" PROJ_PATH="$PROJ_ROOT" APP_PATH="$APP_ROOT" FAKE_CRONTAB="$T/crontab" DESK_CRON_SRC="$SRC" \
    ACCEPT_CRON_LOG_DIR="$T/log" "$@" bash -c '
    do_log() { echo "$*"; }
    do_require_bin() { return 0; }
    source "$LOAD"
    do_spl_accepted_close_install_cron' >"$T/o" 2>&1
}
before="$(md5sum <"$T/crontab")"
cron; rc=$?
[[ $rc -eq 0 && "$(md5sum <"$T/crontab")" == "$before" ]] && grep -q 'do_spl_accepted_close >> .*/cron.out 2>&1 # csi-spl:accepted-close$' "$T/o" &&
  pass "11. dry run: the diff, nothing written" || fail "11. dry rc=$rc $(cat "$T/o")"
cron ACCEPT_CRON_ACTION=check && fail "11. check passed with no line" || pass "11. check fails while not installed"
cron DRY_RUN=0; rc=$?
# shellcheck disable=SC2016 # $HOME stays literal in the line
want="* * * * * cd $SRC/csi-spl-orc && PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:\$HOME/.local/bin flock -n $T/log/accepted-close.cron.lock env DRY_RUN=0 ./run -a do_spl_accepted_close >> $T/log/cron.out 2>&1 # csi-spl:accepted-close"
[[ $rc -eq 0 ]] && grep -qxF "$want" "$T/crontab" && grep -q 'desk-reconcile$' "$T/crontab" && grep -q 'accepted-close-not-this$' "$T/crontab" &&
  pass "11. DRY_RUN=0: one exact every-minute line, the other lines kept" || fail "11. install rc=$rc: $(cat "$T/crontab") $(cat "$T/o")"
cp "$T/crontab" "$T/ct.1"; cron DRY_RUN=0
cmp -s "$T/crontab" "$T/ct.1" && [[ $(grep -c '# csi-spl:accepted-close$' "$T/crontab") == 1 ]] && pass "11. a second install changes nothing" || fail "11. idempotent: $(cat "$T/crontab")"
cron ACCEPT_CRON_ACTION=check && grep -q 'OK the accepted close is installed' "$T/o" && pass "11. check passes once installed" || fail "11. check: $(cat "$T/o")"
cron DRY_RUN=0 ACCEPT_CRON_ACTION=remove
! grep -q '# csi-spl:accepted-close$' "$T/crontab" && grep -q 'desk-reconcile$' "$T/crontab" && grep -q 'accepted-close-not-this$' "$T/crontab" &&
  pass "11. remove takes only its line" || fail "11. remove: $(cat "$T/crontab")"
cron ACCEPT_CRON_ACTION=bogus; rc=$?
(( rc == 1 )) && grep -q 'FATAL ACCEPT_CRON_ACTION' "$T/o" && pass "11. a bad action is refused" || fail "11. bad action rc=$rc"

# --- 11b. no override: the log dir derives from SPL_VAR_APP_DIR (r74-01) ----------
cron ACCEPT_CRON_LOG_DIR= SPL_VAR_APP_DIR="$T/var" DRY_RUN=1; rc=$?
(( rc == 0 )) && grep -qF "flock -n $T/var/accepted-close/accepted-close.cron.lock " "$T/o" && grep -qF ">> $T/var/accepted-close/cron.out 2>&1" "$T/o" && [[ ! -e "$T/var" ]] &&
  pass "11b. no override: the lock and cron.out sit under \$SPL_VAR_APP_DIR/accepted-close, a dry run creates nothing" || fail "11b. derived log dir rc=$rc $(cat "$T/o")"

# --- 12. a land train range holds a neighbour's commit (spec 206 R12) --------------------------
# nb <msg> <journal> <sha> [ts] [author] [reviewer] [task]: a review of <sha>
# by <reviewer> (default g-902) for <author> (default c-902), as review()
# does for c-901; its PASS row at <ts> (default now); the reviewer's brief
# gains a row, so a lane's older rounds still re-verify
nb() {
  local ts="${4:-$(date -u +%Y-%m-%dT%H:%M:%SZ)}" au="${5:-c-902}" rv="${6:-g-902}" tk="${7:-dispatch-nbtest}"
  mkdir -p "$SP/$rv/lifetime" "$SP/$au/lifetime/push-master"
  python3 -c 'import json,sys; print(json.dumps({"v":1,"msg_id":sys.argv[1],"task_id":sys.argv[5],"from":sys.argv[4],"to":"c-002","kind":"result","ts":"2026-10-28T12:00:00Z",
    "body":"review done\nreview: "+sys.argv[4]+"@boxa grok PASS "+sys.argv[3]+" ran: bash spl-x.tst.sh | read: 1 PASS | log: "+sys.argv[4]+"@boxa:"+sys.argv[2]}))' \
    "$1" "$2" "$3" "$rv" "$tk" >"$SP/c-002/archive/20261028T120000Z--$rv--${1:0:8}.json"
  [[ -s "$SP/$rv/lifetime/brief.md" ]] || printf '| author | task | sha |\n|---|---|---|\n' >"$SP/$rv/lifetime/brief.md"
  printf '| %s@boxa (claude) | %s | %s |\n' "$au" "$tk" "${3:0:12}" >>"$SP/$rv/lifetime/brief.md"
  printf 'PASS %s %s %s %s %s %s\n' "$ts" "$1" "$tk" "$au" "$rv" "$3" >>"$LOG"
}
# rec <lane> <base> <top> [ts]: the range as _spl_land_train_record writes it (at <ts>, default now)
rec() { mkdir -p "$SP/$1/lifetime/push-master"; echo "${4:-$(date -u +%FT%TZ)} $2..$3" >>"$SP/$1/lifetime/push-master/pushes.log"; }
# train12 [x] [subject]: c-902's commit N (subject <subject>) on master's
# base, c-901's reviewed commit B (plus, with x, an unreviewed c-901 commit
# X) stacked on N and pushed as ONE train push. Sets M0 N TOP (and X).
train12() {
  fresh
  M0="$(git -C "$L" rev-parse HEAD)"
  lc 3 beta "feat(orc, SPL-1): beta"; review "$M1"
  sed -i '9s/.*/neighbour/' "$O/f.txt"; git -C "$O" add f.txt && git -C "$O" "${G[@]}" commit -qm "${2:-feat(orc, SPL-2): neighbour}"
  N="$(git -C "$O" rev-parse HEAD)"
  git -C "$O" fetch -q origin "+refs/heads/review/b5test:refs/remotes/origin/review/b5test"
  git -C "$O" "${G[@]}" cherry-pick origin/review/b5test >/dev/null
  if [[ -n "${1:-}" ]]; then sed -i '12s/.*/extra/' "$O/f.txt"; git -C "$O" add f.txt && git -C "$O" "${G[@]}" commit -qm "fix(orc, SPL-1): unreviewed extra"; X="$(git -C "$O" rev-parse HEAD)"; fi
  TOP="$(git -C "$O" rev-parse HEAD)"
  git -C "$O" push -q origin HEAD:master
}
M3=33333333-0000-4000-8000-000000000003
train12
nb "$M3" "$T/journal.jsonl" "$N"; rec c-902 "$M0" "$N"; rec c-901 "$M0" "$TOP"
acc; rc=$?
if (( rc == 0 )) && [[ "$(accepted)" == 2 ]] && grep -qF -- "--body ACCEPTED (auto, spec 157 rule 2, automation.log $M1): on master $TOP" "$T/sends.log"; then
  pass "12. GREEN: a train range holding a neighbour's commit its own PASS reviewed -> rc 0, ACCEPTED on master ${TOP:0:12}"
else fail "12. neighbour in range: rc=$rc sends=$(cat "$T/sends.log") out=$(tail -4 "$T/out")"; fi
train12
rec c-902 "$M0" "$N"; rec c-901 "$M0" "$TOP"
acc; red 12 "the neighbour's commit in the range, reviewed by no PASS" 3 $?
train12
nb "$M3" "$T/journal-empty.jsonl" "$N"; rec c-902 "$M0" "$N"; rec c-901 "$M0" "$TOP"
acc; red 12 "the neighbour's PASS row whose journal never ran the test" 3 $?
train12 x
nb "$M3" "$T/journal.jsonl" "$N"; rec c-902 "$M0" "$TOP"; rec c-901 "$M0" "$TOP"
acc; red 12 "the lane's unreviewed commit, held by the neighbour's whole-train range too" 3 $?
train12
nb "$M3" "$T/journal.jsonl" "$N"; rec c-902 "$M0" "$M0"; rec c-901 "$M0" "$TOP"
acc; red 12 "the neighbour's PASS reviewed the commit, but no range of the neighbour holds it" 3 $?
train12
nb "$M3" "$T/journal.jsonl" "$N"; rec c-902 "$M0" "$M0"; rec c-902 "$N" "$TOP"; rec c-901 "$M0" "$TOP"
acc; red 12 "the neighbour's range reaches the commit only from below its base (N..TOP, the commit is N)" 3 $?
# round2: c-902 commits a fix on the train's top, its review branch (the
# lanes share one .git on a box: the lane's clone fetches it). Sets R2.
round2() {
  sed -i '1s/.*/round2/' "$O/f.txt"; git -C "$O" add f.txt && git -C "$O" "${G[@]}" commit -qm "fix(orc, SPL-2): round 2"
  R2="$(git -C "$O" rev-parse HEAD)"
  git -C "$O" push -q origin HEAD:refs/heads/review/nb2
  git -C "$L" fetch -q origin "+refs/heads/review/nb2:refs/remotes/origin/review/nb2"
}
M4=44444444-0000-4000-8000-000000000004 M5=55555555-0000-4000-8000-000000000005
# review FAIL r2 W1 (c-219): round 1 PASS on N, then the whole train
# M0..TOP is pushed for both lanes, then c-902's round 2 PASS on R2 (TOP..R2)
train12 x
nb "$M3" "$T/journal.jsonl" "$N" 2026-01-01T00:00:01Z
rec c-902 "$M0" "$TOP" 2026-01-01T00:00:02Z; rec c-901 "$M0" "$TOP"
acc; red 12 "the lane's unreviewed X, round 1 of the neighbour only" 3 $?
round2; nb "$M4" "$T/journal.jsonl" "$R2" 2026-01-01T00:00:03Z
acc; red 12 "the lane's unreviewed X, the neighbour's round 2 PASS on a fix above the whole train (its range pushed before that PASS)" 3 $?
train12
nb "$M3" "$T/journal.jsonl" "$N" 2026-01-01T00:00:01Z
rec c-902 "$M0" "$TOP" 2026-01-01T00:00:02Z; rec c-901 "$M0" "$TOP"
round2; nb "$M4" "$T/journal.jsonl" "$R2" 2026-01-01T00:00:03Z
acc; rc=$?
(( rc == 0 )) && [[ "$(accepted)" == 2 ]] &&
  pass "12. GREEN: the neighbour's newest PASS is round 2; its round 1 PASS (an older row) still covers N -> rc 0, ACCEPTED" ||
  fail "12. older neighbour row: rc=$rc sends=$(cat "$T/sends.log") out=$(tail -4 "$T/out")"
train12 x
nb "$M3" "$T/journal.jsonl" "$N"; rec c-902 "$M0" "$N"; rec c-901 "$M0" "$TOP"
nb "$M5" "$T/journal.jsonl" "$X" "" c-901 g-903 dispatch-other
acc ACCEPT_TASK="$TASK"; red 12 "the lane's unreviewed X, reviewed only by the lane's OWN PASS on another task (not ANOTHER lane)" 3 $?
train12 "" "feat(orc): neighbour without a key"
nb "$M3" "$T/journal.jsonl" "$N"; rec c-902 "$M0" "$N"; rec c-901 "$M0" "$TOP"
acc; rc=$?
(( rc == 0 )) && [[ "$(accepted)" == 2 ]] &&
  pass "12. GREEN: the neighbour's commit cites no SPL key: check 9 is its own lane's, rc 0, ACCEPTED" ||
  fail "12. neighbour no key: rc=$rc out=$(tail -4 "$T/out")"

# --- 13. a train lane under the top: CI on the train's pushed sha (spec 206 R12) ---------------
# c-901's reviewed B lands first in the train, c-902's commit on top of it,
# one push of the top: gh has no run for B (it was never a pushed head)
train13() {
  fresh
  M0="$(git -C "$L" rev-parse HEAD)"
  lc 3 beta "feat(orc, SPL-1): beta"; review "$M1"
  LANDED="$(git -C "$L" rev-parse HEAD)"
  git -C "$O" fetch -q origin "+refs/heads/review/b5test:refs/remotes/origin/review/b5test"
  git -C "$O" merge -q --ff-only origin/review/b5test
  sed -i '9s/.*/neighbour/' "$O/f.txt"; git -C "$O" add f.txt && git -C "$O" "${G[@]}" commit -qm "feat(orc, SPL-2): neighbour"
  TOP="$(git -C "$O" rev-parse HEAD)"
  git -C "$O" push -q origin HEAD:master
  rec c-901 "$M0" "$LANDED"
  echo '[]' >"$T/gh.runs.$LANDED"
}
train13; rec c-902 "$LANDED" "$TOP"
acc; rc=$?
if (( rc == 0 )) && [[ "$(accepted)" == 2 ]] && grep -qF -- "--body ACCEPTED (auto, spec 157 rule 2, automation.log $M1): on master $LANDED" "$T/sends.log"; then
  pass "13. GREEN: a train lane under the top, no run on its own sha -> CI read on the pushed top, rc 0, ACCEPTED on master ${LANDED:0:12}"
else fail "13. under the top: rc=$rc sends=$(cat "$T/sends.log") out=$(tail -4 "$T/out")"; fi
train13; rec c-902 "$LANDED" "$TOP"
printf '%s\n' '[{"workflowName":"10 ci","status":"completed","conclusion":"failure"}]' >"$T/gh.runs.$TOP"
acc; red 13 "the train's pushed top red" 7 $?
grep -q "CI red on the train's top ${TOP:0:12} (the lane's own ${LANDED:0:12} has no run)" "$T/out" && ! grep -q 'the lane must fix it' "$T/out" &&
  pass "13. the refusal names the train's top and does not blame the lane" || fail "13. top: $(tail -3 "$T/out")"
train13
acc; rc=$?
(( rc == 8 )) && [[ "$(accepted)" == 0 ]] && grep -q 'DEFER .*CI not finished.*none started' "$T/out" &&
  pass "13. no run on the lane's sha and no recorded range after it -> DEFER rc 8" || fail "13. no next: rc=$rc $(tail -3 "$T/out")"

# --- 14. the start watermark: a first install judges no older review (SPL-8423) ----------------
fresh
lc 3 alpha "feat(orc, SPL-1): alpha"; review "$M1"; push || fail "14. push"
nb "$M3" "$T/journal.jsonl" "$(git -C "$L" rev-parse HEAD)" 2026-01-01T00:00:01Z c-903 g-903 dispatch-retired
sed -i "s/^PASS [^ ]* $M1 /PASS 2026-01-01T00:00:00Z $M1 /" "$LOG"
acc ACCEPT_AUTHOR=; rc=$?
since="$(cat "$SP/dispatch/accepted-close/since" 2>/dev/null)"
if (( rc == 0 )) && [[ ! -s "$T/sends.log" && "$since" =~ ^20[0-9-]+T[0-9:]+Z$ ]] && ! grep -q ' accepted-close ' "$LOG" && grep -q '0 reviewed lane(s) judged' "$T/out"; then
  pass "14. first run, 2 old reviews (one landed, one with no worktree): 0 sends, no refusal logged, watermark $since written"
else fail "14. first run: rc=$rc since=$since sends=$(cat "$T/sends.log") log=$(grep accepted-close "$LOG") out=$(tail -4 "$T/out")"; fi
acc ACCEPT_AUTHOR=; rc=$?
(( rc == 0 )) && [[ ! -s "$T/sends.log" && "$(cat "$SP/dispatch/accepted-close/since")" == "$since" ]] &&
  pass "14. the next run keeps the watermark and still skips the old reviews silently" || fail "14. second run: rc=$rc sends=$(cat "$T/sends.log")"
# a new lane history on the same box (the watermark kept), the old c-903 row still in the log
fresh; mkdir -p "$SP/dispatch/accepted-close"; echo "$since" >"$SP/dispatch/accepted-close/since"
nb "$M3" "$T/journal.jsonl" "$(git -C "$L" rev-parse HEAD)" 2026-01-01T00:00:01Z c-903 g-903 dispatch-retired
lc 9 beta "feat(orc, SPL-1): beta"; review "$M2"; push || fail "14. push 2"
acc ACCEPT_AUTHOR=; rc=$?
(( rc == 0 )) && [[ "$(accepted)" == 2 ]] && grep -qF -- "--body ACCEPTED (auto, spec 157 rule 2, automation.log $M2)" "$T/sends.log" && ! grep -q "c-903" "$T/sends.log" &&
  pass "14. a review after the watermark is judged as before -> ACCEPTED; the old one stays skipped" ||
  fail "14. after watermark: rc=$rc sends=$(cat "$T/sends.log") out=$(tail -4 "$T/out")"

# --- 15. a takeover's original lane gets ACCEPTED too (SPL-8307) --------------------------------
# tk <Takeover-Of value or empty> [registry row: 1|0]: a landed, reviewed lane
# c-901 whose brief names the lane it took over; c-595's own brief's task
tk() {
  fresh
  lc 3 alpha "feat(orc, SPL-1): alpha"; review "$M1"; push || fail "15. push"
  mkdir -p "$SP/c-595/lifetime"
  printf '# Lane brief: TAKEOVER r1\n\nIssue: SPL-1\nTask: %s\n' "$TASK" >"$SP/c-901/lifetime/brief.md"
  [[ -z "$1" ]] || printf 'Takeover-Of: %s\n' "$1" >>"$SP/c-901/lifetime/brief.md"
  printf '# Lane brief: the original\n\nTask: dispatch-orig\n' >"$SP/c-595/lifetime/brief.md"
  [[ "${2:-1}" == 0 ]] || printf 'c-595\tclaude\t%%3\t%s/o595\t20261028T000000Z\n' "$T" >>"$SP/registry.tsv"
}
tk c-595@boxa
landed="$(git --git-dir="$B" rev-parse master)"
acc; rc=$?
want="SEND --from c-002 --to c-595 --kind result --task dispatch-orig --body ACCEPTED (auto, spec 157 rule 2, automation.log $M1): on master $landed"
if (( rc == 0 )) && [[ "$(accepted)" == 3 ]] && grep -qxF "$want" "$T/sends.log" &&
  [[ "$(grep -- '--kind result' "$T/sends.log" | grep -oE -- '--to [a-z]-[0-9]{3}' | paste -sd,)" == "--to c-901,--to g-901,--to c-595" ]]; then
  pass "15. GREEN: Takeover-Of: c-595@boxa, c-595 live -> the same ACCEPTED to c-595 on its own task dispatch-orig, after the author and the reviewer"
else fail "15. takeover: rc=$rc sends=$(cat "$T/sends.log") out=$(tail -4 "$T/out")"; fi
grep -qE " accepted-close $M1 action=accepted .* audit_rc=0 takeover=c-595@boxa takeover_rc=0$" "$LOG" &&
  grep -q -- "--kind note .*the taken-over lane c-595@boxa takeover_rc=0" "$T/sends.log" &&
  pass "15. the log line and the audit note name the taken-over lane" || fail "15. log: $(cat "$LOG") sends=$(cat "$T/sends.log")"
acc
[[ "$(accepted)" == 3 ]] && pass "15. once: the next run sends nothing again" || fail "15. resent: $(cat "$T/sends.log")"
tk ""
acc; rc=$?
(( rc == 0 )) && [[ "$(accepted)" == 2 ]] && ! grep -q 'c-595' "$T/sends.log" && grep -qE " accepted-close $M1 action=accepted .* audit_rc=0$" "$LOG" &&
  pass "15. CONTROL: no Takeover-Of line -> 2 ACCEPTED as before, the log line unchanged" || fail "15. no link: rc=$rc sends=$(cat "$T/sends.log") log=$(cat "$LOG")"
tk c-595@boxa 0
acc; rc=$?
(( rc == 0 )) && [[ "$(accepted)" == 2 ]] && ! grep -q -- '--to c-595' "$T/sends.log" && grep -qE " accepted-close $M1 action=accepted .* takeover=c-595@boxa takeover_rc=gone$" "$LOG" &&
  pass "15. CONTROL: the original lane gone (no registry.tsv row) -> rc 0, no send to it, takeover_rc=gone" || fail "15. gone: rc=$rc sends=$(cat "$T/sends.log") log=$(cat "$LOG")"
tk c-595@boxb 0
acc; rc=$?
(( rc == 0 )) && [[ "$(accepted)" == 3 ]] && grep -q -- '--to c-595@boxb --kind result --task dispatch-orig ' "$T/sends.log" &&
  pass "15. the original lane on another box -> sent through the relay to c-595@boxb" || fail "15. remote: rc=$rc sends=$(cat "$T/sends.log")"
tk c-595@boxa
acc DRY_RUN=1; rc=$?
(( rc == 0 )) && [[ ! -s "$T/sends.log" ]] && grep -q '^PLAN c-002 -> c-595, taken over by c-901 (task dispatch-orig, kind result): ACCEPTED (auto' "$T/out" &&
  pass "15. the dry run plans the ACCEPTED to c-595 and sends nothing" || fail "15. dry: rc=$rc $(cat "$T/out")"

# --- 16. the close, 180 s after the ACCEPTED (SPL-9987) -------------------------------------------
# the stub close: one line per call, and the id's row leaves registry.tsv
# shellcheck disable=SC2016 # expanded by the stub
printf '#!/bin/sh\necho "$*" >>"$SEND_LOG.closed"\nls "$SPOOL_ROOT/dispatch/lane-rotate" >>"$SEND_LOG.marks" 2>/dev/null\n[ -n "$CLOSE_FAILS" ] || { sed -i "/^$2\t/d" "$SPOOL_ROOT/registry.tsv"; rm -f "$SPOOL_ROOT/agents/$2.json"; }\n' >"$T/close.sh"
T0="$(date -ud 2026-12-01T10:00:00Z +%s)"
# mail <seat> <from> <hh:mm:ss> <kind> <body>: one message in the seat's archive
mail() {
  mkdir -p "$SP/$1/inbox" "$SP/$1/archive"
  jq -nc --arg i "m-$RANDOM-$3" --arg f "$2" --arg t "2026-12-01T$3Z" --arg k "$4" --arg b "$5" --arg to "$1" \
    '{v: 1, msg_id: $i, task_id: "dispatch-x", ts: $t, from: $f, to: $to, kind: $k, body: $b}' >"$SP/$1/archive/$3-$RANDOM.json"
}
# seat: a pushed lane c-901, the lease held on another box, an old inbox
seat() { fresh; : >"$T/sends.log.closed"; printf 'c-003@boxb %s\n' "$(date +%s)" >"$SP/dispatch/lease"; }
# cl <seconds after T0> [VAR=value]...: one run over all lanes at that time
cl() { local s="$1"; shift; acc ACCEPT_AUTHOR= ACCEPT_NOW=$((T0 + s)) ACCEPT_CLOSE_CMD="$T/close.sh" "$@"; }
closes() { grep -c . "$T/sends.log.closed"; }
notes() { grep -c -- '--to c-003@boxb --kind note --task accepted-close ' "$T/sends.log"; }
OKM="ACCEPTED: c-003@boxb: taken over. Run /exit-clean."
seat; mail c-901 c-003@boxb 10:00:00 note "$OKM"
cl 179; [[ "$(closes)" == 0 ]] && pass "16. ACCEPTED at t: no close at t+179 s" || fail "16. early: $(cat "$T/out")"
cl 180 DRY_RUN=1; [[ "$(closes)" == 0 ]] && grep -q '^PLAN close and retire c-901' "$T/out" && pass "16. the dry run only plans the close" || fail "16. dry: $(cat "$T/out")"
cp "$SP/registry.tsv" "$T/reg"; cl 180
[[ "$(cat "$T/sends.log.closed")" == "--agent c-901 --retire" && "$(notes)" == 0 ]] && pass "16. one close and retire at t+180 s, the lease on another box" || fail "16. t+180: $(cat "$T/out")"
cp "$T/reg" "$SP/registry.tsv"; cl 240; [[ "$(closes)" == 1 ]] && pass "16. a second run makes no second close, also with the row back" || fail "16. twice: $(cat "$T/out")"
# stays <label> <verdict> <notes> <words>: two runs, no close, one record and <notes> notes with those words
stays() {
  cl 180; cl 240
  if [[ "$(closes)" == 0 && "$(notes)" == "$3" && "$(grep -cE " $2 note_rc=0 why=.*$4" "$SP/dispatch/accepted-close/closed.log")" == 1 ]]; then pass "16. $1 -> no close, one line ($2)"
  else fail "16. $1: closes=$(closes) notes=$(notes) log=$(cat "$SP/dispatch/accepted-close/closed.log") out=$(tail -3 "$T/out")"; fi
}
seat; mail c-901 c-003@boxb 10:00:00 note "$OKM"; lc 3 alpha "feat(orc, SPL-1): alpha"
stays "an unpushed commit" held 1 "is on no remote branch"
git -C "$L" push -q origin HEAD:refs/heads/review/late; cl 300
[[ "$(closes)" == 1 ]] && pass "16. once that commit is pushed, the next run closes it" || fail "16. after the push: $(cat "$T/out")"
seat; mail c-901 c-003@boxb 10:00:00 note "$OKM"; echo x >"$L/new.txt"
stays "an uncommitted file" held 1 "uncommitted work in .*new.txt"
seat; mail c-901 c-003@boxb 10:00:00 note "$OKM"; rm -rf "$L"
stays "a worktree that cannot be read" held 1 "cannot be read"
seat; mail c-901 c-003@boxb 10:00:00 note "$OKM"; mail c-901 c-003@boxb 10:01:00 note "one more thing"
stays "a newer note of the holder" held 1 "1 newer message"
seat; mail c-901 c-003@boxb 10:00:00 note "$OKM"; mail c-901 c-001 10:01:00 reject "REJECT: fix it"
stays "a newer REJECT" held 1 "REJECT .*newer than any ACCEPTED"
seat; mail c-901 c-003@boxb 10:00:00 note "$OKM"; echo 'c-901@boxa' >"$SP/dispatch/review-standing.conf"
stays "a standing seat" kept 0 "standing seat"
seat; printf 'c-001\tclaude\t%%9\t%s\t20261028T000000Z\n' "$L" >>"$SP/registry.tsv"; mail c-001 c-003@boxb 10:00:00 note "$OKM"
stays "a role seat" kept 0 "role"
seat; mail c-901 c-003@boxb 10:00:00 note "$OKM"; cl 180 CLOSE_FAILS=1; cl 240 CLOSE_FAILS=1
[[ "$(closes)" == 1 && "$(notes)" == 1 ]] && grep -q ' failed ' "$SP/dispatch/accepted-close/closed.log" && pass "16. a close that did not retire the id -> one note, never tried twice" || fail "16. failed close: $(cat "$T/out")"
# SPL-7970: the close leaves lane-rotate/closed.<id>, there before the close starts; a failed one takes it back
seat; : >"$T/sends.log.marks"; mkdir -p "$SP/dispatch/lane-rotate" "$SP/agents"; echo '{}' >"$SP/agents/c-901.json"; mail c-901 c-003@boxb 10:00:00 note "$OKM"; cl 180
[[ "$(closes)" == 1 && -s "$SP/dispatch/lane-rotate/closed.c-901" ]] && grep -qx closed.c-901 "$T/sends.log.marks" && pass "16. a close leaves its lane-rotate mark, written first" || fail "16. mark: $(cat "$T/out")"
seat; mkdir -p "$SP/dispatch/lane-rotate" "$SP/agents"; echo '{}' >"$SP/agents/c-901.json"; mail c-901 c-003@boxb 10:00:00 note "$OKM"; cl 180 CLOSE_FAILS=1
[[ "$(closes)" == 1 && ! -e "$SP/dispatch/lane-rotate/closed.c-901" ]] && pass "16. a failed close leaves no mark" || fail "16. mark after a failed close: $(cat "$T/out")"
# quiet <label>: no close, no note
quiet() { cl 180; [[ "$(closes)" == 0 && ! -s "$T/sends.log" ]] && pass "16. $1 -> no close, nothing sent" || fail "16. $1: $(cat "$T/out")"; }
seat; mail c-901 g-901 10:00:00 note "$OKM"; quiet "the sender is no dispatch seat, its text names one"
seat; mail c-901 c-003@boxb 10:00:00 note "Not yet ACCEPTED"; quiet "ACCEPTED is not the first word"
seat; mail c-901 c-003@boxb 10:00:00 note "$OKM"; sed -i 's/20261028T/20261202T/' "$SP/registry.tsv"; quiet "a reused id, the ACCEPTED older than the seat"
seat; mail c-901 c-003@boxb 10:00:00 note "$OKM"; echo 'c-003@boxb 1' >"$SP/dispatch/lease"; quiet "a stale lease"

# --- 17. the author left at READY: no ACCEPTED, no refusal (SPL-9987) -------------------------
fresh; mkdir -p "$SP/dispatch/accepted-close"; echo 2026-01-01T00:00:00Z >"$SP/dispatch/accepted-close/since"
lc 3 alpha "feat(orc, SPL-1): alpha"; review "$M1"; push || fail "17. push"
sed -i '/^c-901/d' "$SP/registry.tsv"; printf '%s\tworktree\tc-901\tboxa\tb\t2026-12-01T00:00:00Z\n' "$L" >"$SP/workdirs.tsv"
acc ACCEPT_AUTHOR=; rc=$?
(( rc == 0 )) && [[ ! -s "$T/sends.log" ]] && ! grep -q ' accepted-close ' "$LOG" && pass "17. an author that left: nothing sent, no refusal" || fail "17. gone: rc=$rc $(cat "$T/sends.log" "$T/out")"

# --- 18. the cron script's switch -----------------------------------------------------------------
mkdir -p "$T/box/orc/src/bash/scripts" "$T/box/orc/lib/bash/funcs"
cp "$PROJ_ROOT/src/bash/scripts/accepted-close-cron.sh" "$T/box/orc/src/bash/scripts/"; cp "$PROJ_ROOT/lib/bash/funcs/spl-cloud-cnf.func.sh" "$T/box/orc/lib/bash/funcs/"
# shellcheck disable=SC2016 # expanded by the stub
printf '#!/bin/sh\necho "OK seat $* DRY_RUN=$DRY_RUN S=$ACCEPT_CLOSE_S POST=$LANE_END_POST"\n' >"$T/box/orc/run"; chmod +x "$T/box/orc/run"
swc() { env ACCEPT_CNF="$APP_ROOT/csi-spl-cnf/csi-spl/all.env.yaml" "$@" bash "$T/box/orc/src/bash/scripts/accepted-close-cron.sh" 2>&1; }
got="$(swc)"; rc=$?; [[ $rc == 0 && -z "$got" ]] && pass "18. the cnf as committed: off, nothing runs" || fail "18. off: rc=$rc $got"
echo 'SPOOL_BOX_ACCEPTED_CLOSE=1' >"$T/box.env"; got="$(swc SPOOL_BOX_ENV="$T/box.env")"
[[ "$got" == *"-a do_spl_accepted_close DRY_RUN=0 S=180 POST=0" ]] && pass "18. on by this box's box.env: a live run, 180 s, no end posts" || fail "18. on: $got"
got="$(swc ACCEPT_CNF=/nonexistent)"; rc=$?; [[ $rc == 2 && "$got" == *"FATAL no switch"* ]] && pass "18. no cnf -> exit 2, one line that names the switch" || fail "18. bad: rc=$rc $got"

# --- 19. mail older than the seat is skipped by its file name (SPL-10329) -------------------------
# The work is counted, not timed: a sitecustomize logs each json.load.
mkdir -p "$T/count"; printf 'import json, os\n_load = json.load\ndef load(h, *a, **k):\n    with open(os.environ["PARSED"], "a") as log:\n        log.write(h.name + "\\n")\n    return _load(h, *a, **k)\njson.load = load\n' >"$T/count/sitecustomize.py"
# nm <file name> <ts> <msg_id> [body] [from]: one mail in the seat folder $T/nm
nm() { jq -nc --arg t "$2" --arg i "$3" --arg b "${4:-a note}" --arg f "${5:-c-003@boxb}" '{v: 1, msg_id: $i, ts: $t, from: $f, kind: "note", body: $b}' >"$T/nm/archive/$1.json"; }
# ml <label> <files parsed> <expected line> [registered]: one read of $T/nm
ml() {
  local got n; : >"$T/parsed"
  # shellcheck source=../run/spl-accepted-close.func.sh
  got="$(. "$PROJ_ROOT/src/bash/run/spl-accepted-close.func.sh"; PARSED="$T/parsed" PYTHONPATH="$T/count" _spl_accepted_close_mail "$T/nm" "${4-20261201T100000Z}" | tr '\037' ' ')"
  n="$(grep -c . "$T/parsed")"
  if [[ "$n" == "$2" && "$got" == "$3" ]]; then pass "19. $1 -> $n parsed, '$got'"; else fail "19. $1: parsed $n (want $2), got '$got' (want '$3')"; fi
}
mkdir -p "$T/nm/inbox" "$T/nm/archive"; ml "an empty folder" 0 ""
for i in {100..199}; do nm "20261120T0${i:1:1}0${i:2}00Z--c-003-old-$i" "2026-11-20T0${i:1:1}:0${i:2}:00Z" "old-$i" "ACCEPTED: an older seat's"; done
nm 20261201T110000Z--c-003-acc 2026-12-01T11:00:00Z acc "ACCEPTED: done"; nm 20261201T110100Z--c-003-more 2026-12-01T11:01:00Z more
ml "100 old mails and 2 new ones" 2 "2026-12-01T11:00:00Z acc 1"
ml "a seat whose start is not known" 102 "2026-12-01T11:00:00Z acc 1" ""
nm 20261201T113000Z--c-003-late 2026-12-01T09:00:00Z late "ACCEPTED: before the seat"; ml "a name newer than its ts: the ts decides" 3 "2026-12-01T11:00:00Z acc 1"
nm no-time 2026-12-01T12:00:00Z plain "ACCEPTED: again"; ml "a name with no time is parsed" 4 "2026-12-01T12:00:00Z plain 0"
rm -f "$T"/nm/archive/{no-time,20261201T*}.json; nm 20261130T230000Z--c-003-offset 2026-12-01T13:00:00+14:00 offset "ACCEPTED: done"
ml "an ACCEPTED whose name is inside the margin is found" 1 "2026-12-01T13:00:00+14:00 offset 0"

# --- 20. the cost, counted in processes, never seconds (SPL-10288) ---------------------------------
[[ ! -s "$MISSING" ]] && pass "20. no function is missing from IN_ORC_RUN" || fail "20. add the run file of: $(sort -u "$MISSING" | xargs)"
# a run file forks dirname at load: a shim counts the starts of one push and one action run
mkdir -p "$T/shim"
printf '#!/bin/sh\necho dirname >>"%s/starts"\nexec "%s" "$@"\n' "$T" "$(command -v dirname)" >"$T/shim/dirname"; chmod +x "$T/shim/dirname"
cost() { fresh; lc 3 alpha "feat(orc, SPL-1): alpha"; review "$M1"; : >"$T/starts"; PATH="$T/shim:$PATH" push || fail "20. push"
  np=$(grep -c . "$T/starts"); : >"$T/starts"; acc PATH="$T/shim:$PATH"; rc=$?; na=$(grep -c . "$T/starts"); }
cost
((rc == 0 && np <= 20 && na <= 10)) && pass "20. one push starts $np dirname (at most 20), one action run $na (at most 10)" ||
  fail "20. push $np dirname (max 20), action rc=$rc $na dirname (max 10): are all run files loaded again?"
IN_ORC_RUN="" cost
((rc == 0 && np > 20 && na > 10)) && pass "20. CONTROL: every run file loaded -> push $np, action $na dirname (red)" || fail "20. CONTROL: rc=$rc push $np action $na"

echo "spl-accepted-close: ${fails} failure(s)"
[ "$fails" -eq 0 ]
