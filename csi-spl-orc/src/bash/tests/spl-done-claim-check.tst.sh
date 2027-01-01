#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_done_claim_check (SPL-2265, owner t1 b61851fb row D2): a
# lane result with no sha, or a sha not on a trunk, 15 min after it was sent,
# is ONE note to the dispatch lease holder; a landed sha is not. A short (9
# hex) sha resolves; a sha of another repo is checked in that repo. Two
# throwaway repos with bare origins play the trunks; the spool is a temp dir;
# the sender is a stub that logs. SPL-2313: a seat / reviewer / plan lane, known
# by its slug (its worktree branch, or the retired row in workdirs.tsv), is
# verdict seat with no note; a sha on a remote branch of a lane still in the
# registry is pending until that lane is gone. SPL-2327: a sha that is no
# object in any repo is rewritten (landed, no note) when exactly one trunk
# commit after the lane's spawn (else 48 h) carries the result's SPL key;
# else it alerts "not an object in any repository". SPL-2332: a 32-hex md5,
# or a token after an "md5" label, is no sha (SPL-6074: nor the hex of an
# image tag src-<hex>). SPL-2338: a body with a sha line
# claims only that line's shas; a sha quoted on another line raises nothing.
# SPL-2420: a sha on the trunk of a cnf customer repo (env.box.landed_repos,
# LANE_LANDED_CNF in the sandbox) whose clone is on this box is landed; a sha
# in no known repo still alerts; a clone on another box is skipped. SPL-2560:
# a commit reachable from origin's refs/notes/* (the release notes) is no sha.
# SPL-2706: an all-digit short sha that is a commit (c-597's "sha: 704617890")
# is a sha; an all-digit token that is no commit is still a run id.
# SPL-2930: a sha on the trunk of the sender lane's OWN repo (its worktree in
# registry.tsv or workdirs.tsv; no cnf list) is landed; a failed fetch of that
# repo judges on its last fetched trunk and says so, never "not an object".
# SPL-3020: a sha the check could not judge (only in a repo whose fetch
# failed; no object anywhere while a repo failed its fetch or the lane's own
# repo was never read) is "not checked", no note; a local-trunk repo (`git
# config spool.localTrunk <branch>`) is judged on that local branch. A lane
# citing a no-object sha below has a registry worktree, as a live lane does.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
# source only the run files the check calls, not all of them (perf p15-01)
export IN_ORC_RUN="spl-done-claim-check spl-lane-issue spl-dispatch-lease spl-brief-header-check spl-lane-mix"
# this box's paths, fixed: no case is about them, and each run derived them anew
# from the live checkout, ~60 ms for every landed-repo read (SPL-10288)
export SPL_ORG_DIR="$T/org" SPL_VAR_APP_DIR="$T/var/org/app" SPL_VAR_ORG_DIR="$T/var/org" SPL_WT_ROOT="$T/org/app-wt"

# mkrepo <name>: a clone of a bare origin with one pushed commit; prints nothing.
mkrepo() {
  git init -q --bare -b master "$T/$1.git"
  git clone -q "$T/$1.git" "$T/$1" 2>/dev/null
  rg "$1" commit -q --allow-empty -m "base $1" && rg "$1" push -q origin HEAD:master
}
rg() { local r="$1"; shift; git -C "$T/$r" -c user.name=t -c user.email=t@example.com "$@"; }
mkrepo spl
mkrepo other
# lettered <repo> <n> <msg>: commit (or amend) HEAD until its first <n> chars hold a
# letter. A body quotes a 9- or 12-char prefix; an all-digit one (1 run in ~70 for 9)
# is a sha only when it is a commit (SPL-2706, case 12): the fixture never quotes one.
lettered() {
  local i
  for i in $(seq 1 50); do
    [[ "$(rg "$1" rev-parse HEAD | cut -c1-"$2")" =~ [a-f] ]] && return 0
    rg "$1" commit -q --amend --allow-empty -m "$3 $i"
  done
  echo "FAIL: the fixture's $3 sha has an all-digit $2-char prefix"; exit 1
}
rg spl commit -q --allow-empty -m landed
lettered spl 9 landed
LANDED=$(rg spl rev-parse HEAD)
rg spl push -q origin HEAD:master
# a review-branch commit whose patch lands on trunk under another sha (a rebase)
rg spl checkout -q -b review HEAD~1
echo fix >"$T/spl/f" && rg spl add f && rg spl commit -q -m "reviewed fix"
lettered spl 9 "reviewed fix"
REVIEW=$(rg spl rev-parse HEAD)
rg spl checkout -q master && rg spl cherry-pick "$REVIEW" >/dev/null && rg spl commit -q --amend -m "reviewed fix, rebased"
rg spl push -q origin HEAD:master
[ "$(rg spl rev-parse HEAD)" != "$REVIEW" ] || { echo "FAIL: the fixture's rebased sha equals the review sha"; exit 1; }
# SPL-2327 trunk commits: a rebased landing per key, SPL-9003 twice, SPL-9004
# 3 days old (outside 48 h), SPL-9005 2 h old (before c-575's spawn, after 48 h)
T0=$(date +%s)
for k in 9001 9003 9003; do rg spl commit -q --allow-empty -m "fix(x, SPL-$k): landed under a new sha"; done
GIT_COMMITTER_DATE="@$((T0 - 3 * 86400))" rg spl commit -q --allow-empty -m "fix(x, SPL-9004): old"
GIT_COMMITTER_DATE="@$((T0 - 7200))" rg spl commit -q --allow-empty -m "fix(x, SPL-9005): before the spawn"
rg spl commit -q --allow-empty -m "fix(x, SPL-90011): a longer key that holds the shorter one"
rg spl push -q origin HEAD:master
rg spl commit -q --allow-empty -m "never pushed"
LOCAL=$(rg spl rev-parse HEAD)
rg other commit -q --allow-empty -m "other repo" && lettered other 12 "other repo" && rg other push -q origin HEAD:master
OTHER=$(rg other rev-parse HEAD)
# SPL-2313 slugs: a live reviewer worktree and a code-lane worktree of the spl repo
rg spl worktree add -q -b a-560-c002-x-i18n-review-agy "$T/wt/a-560" origin/master 2>/dev/null
rg spl worktree add -q -b c-563-c002-fix-thing "$T/wt/c-563" origin/master 2>/dev/null
# a plan lane's commit on a review branch of origin, never on master
rg spl checkout -q -b c-565-plan origin/master && rg spl commit -q --allow-empty -m "plan only" && lettered spl 9 "plan only"
PLANSHA=$(rg spl rev-parse HEAD)
rg spl push -q origin HEAD:refs/heads/review/c-565-c002-radar-step4
rg spl checkout -q -b c-566-wip origin/master && rg spl commit -q --allow-empty -m "wip of a gone lane" && lettered spl 9 "wip of a gone lane"
WIPSHA=$(rg spl rev-parse HEAD)
rg spl push -q origin HEAD:refs/heads/wip/c-566-c002-gone
rg spl checkout -q master

NOW=$(date +%s)
iso() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }
SP="$T/spool"
# msg <dir> <id> <from> <to> <age min> <body>: one v:1 result in <dir>.
msg() {
  mkdir -p "$SP/$1"
  jq -n --arg id "$2" --arg from "$3" --arg to "$4" --arg ts "$(iso $((NOW - $5 * 60)))" --arg body "$6" \
    '{v:1, msg_id:$id, from:$from, to:$to, kind:"result", task_id:"dispatch-b61851fb", ts:$ts, body:$body, files:[]}' \
    >"$SP/$1/$2.json"
}
msg c-002/archive m595 m-595 c-002 30 "closing: all done, tests green, ready"
msg c-002/archive land c-540 c-002 30 "SPL-1 landed: $LANDED fix(orc) - run 38686777677"
msg c-002/inbox  short c-541 c-002 30 "landed ${LANDED:0:9} fix(orc)"
msg c-001/archive other c-542 c-002 30 "landed in the other repo: ${OTHER:0:12}"
msg c-001/inbox  local c-543 c-002 30 "landed $LOCAL"
msg c-543/outbox local c-543 c-002 30 "landed $LOCAL"
msg c-002/inbox  rebased a-551 c-002 30 "review: PASS ${REVIEW:0:9}"
msg c-002/inbox  young c-544 c-002 5 "no sha yet"
msg c-002/inbox  role  c-002 c-001 30 "no sha from a role seat"
msg c-545/outbox self  c-545 c-545 30 "ACK rotation x: c-545 read the handoff"
msg c-002/inbox  uuid  c-546 c-002 30 "task 6b7e8a54-a896-4f24-9c83-80e9722daaa0, run 123456789012"
msg c-002/inbox  sat   c-547@sat c-002 30 "no sha, another box"
msg c-002/inbox  old   c-548 c-002 2000 "no sha, older than the window"
msg c-002/inbox  rev   a-560 c-002 30 "review: FAIL, nothing to land"
msg c-002/inbox  revsha a-560 c-002 25 "review of $LOCAL: PASS"
msg c-002/inbox  seat  c-561 c-002 30 "seat verdict: go"
msg c-002/inbox  plan  m-562 c-002 30 "plan ready on $LOCAL"
msg c-002/inbox  code  c-563 c-002 30 "done, all green"
msg c-002/inbox  noslug c-564 c-002 30 "done, all green"
msg c-002/inbox  pend  c-565 c-002 30 "plan on ${PLANSHA:0:9}, waiting for a go"
msg c-002/inbox  gone  c-566 c-002 30 "wip on ${WIPSHA:0:9}"
msg c-002/inbox  topic m-567 c-002 30 "done, all green"
msg c-002/inbox  rew   c-570 c-002 30 "SPL-9001 landed feedface0123 (fix(x))"
msg c-002/inbox  nokey c-571 c-002 30 "SPL-9002 landed feedface0124"
msg c-002/inbox  twokey c-572 c-002 30 "SPL-9003 landed feedface0125"
msg c-002/inbox  md5   c-573 c-002 30 "landed $LANDED; files md5 d99415cbcf6b5c881b92d0846c5ec4ef 32aab288f7b1648d40275f7c76886015, md5sum=abc123def456"
msg c-002/inbox  sha256 c-578 c-002 30 "landed $LANDED; rc01.sh sha256sum -> 92fd284d8549, sha256 92fd284d8549 of rc01.sh, SHA-256: 92fd284d8549, sha1sum=4a5f55c8a4f3, SHA512 0123abcd4567; rc03.sh sha256 prefix \`da931bbcc8d4\`, rc01.sh (\`sha256sum\` first 12 hex \`a366e7466e55\`)"
msg c-002/inbox  srctag c-579 c-002 30 "landed $LANDED; image spool-pdf:src-73f6cd79d049 pushed (tag src-0a1b2c3d4e5f)"
msg c-002/inbox  old48 c-574 c-002 30 "SPL-9004 landed feedface0126"
msg c-002/inbox  prespawn c-575 c-002 30 "SPL-9005 landed feedface0127"
msg c-002/inbox  rew48 c-576 c-002 30 "SPL-9005 landed feedface0128, see SPL-9002 for the next step"
msg c-002/inbox  grcmd c-577 c-002 30 "Verify gr-cmd-f628a3a8773b **exit 0**; landed $LANDED. Step 1 (gr-cmd-890b4562175b) was exit 0; zip gr-cmd-ab12cd34ef56.zip, request id: cafe0123beef, req=bead4567cafe, gr-cmd dead89abcdef"
printf '# path\tkind\tagent\tbox\tbranch\tfinished_at\n%s\n%s\n%s\n' \
  "$T/wt/c-561	worktree	c-561	box-a	c-561-c002-rel-seat2-claude	$(iso "$NOW")" \
  "$T/wt/m-562	worktree	m-562	box-a	m-562-c002-test-reflection-round-plan	$(iso "$NOW")" \
  "$T/wt/m-567	worktree	m-567	box-a	m-567-c002-done-claim-skip-seat-lanes	$(iso "$NOW")" >"$SP/workdirs.tsv"
printf 'c-565\tclaude\t%%1\t%s\t20261017T000000Z\nc-575\tclaude\t%%2\t%s\t%s\n' "$T/wt/c-565" "$T/wt/c-563" \
  "$(date -u -d "@$((NOW - 3600))" +%Y%m%dT%H%M%SZ)" >"$SP/registry.tsv"
for l in c-571 c-572 c-574; do printf '%s\tclaude\t%%9\t%s\t-\n' "$l" "$T/wt/c-563" >>"$SP/registry.tsv"; done
jq -n '{v:1, msg_id:"note", from:"c-549", to:"c-002", kind:"note", ts:"x", body:"no sha, a note"}' >"$SP/c-002/inbox/note.json"

cat >"$T/send.sh" <<'EOF'
#!/bin/bash
to="" task="" f=""
while [ $# -gt 0 ]; do case "$1" in --to) to="$2"; shift 2 ;; --task) task="$2"; shift 2 ;; --body-file) f="$2"; shift 2 ;; *) shift ;; esac; done
[ "$to" = "${SEND_FAIL:-none}" ] && exit 1
[[ -z "${SEND_NAP:-}" || "$to" == c-009 ]] || { echo "$to" >>"$STUB_LOG.naps"; sleep "$SEND_NAP"; } # case 33b: a slow ask
printf 'SEND %s %s %s\n' "$to" "$task" "$(head -1 "$f")" >>"$STUB_LOG"
EOF
ST="$T/state"
mkdir -p "$SP/dispatch" && echo "c-002@sat $NOW" >"$SP/dispatch/lease"
run() {
  : >"$T/calls.log"
  SNIPPET="do_spl_done_claim_check" in_orc SPOOL_ROOT="$SP" DONE_CLAIM_REPO_DIRS="$T/spl $T/other" DONE_CLAIM_STATE_DIR="$ST" \
    DONE_CLAIM_BOX=box-a DONE_CLAIM_NOW="$NOW" DONE_CLAIM_SEND="$T/send.sh" "$@" >"$T/o" 2>&1
}
verdict() { awk -F'\t' -v k="$1" '$1 == k { print $3 }' "$T/o"; }

# 1. dry run: the verdicts, nothing sent, no ledger
run; rc=$?
v="$(for k in m595 land short other local rebased young role self uuid sat old note rev revsha seat plan code noslug pend gone topic rew nokey twokey md5 sha256 srctag old48 prespawn rew48 grcmd; do printf '%s=%s ' "$k" "$(verdict $k)"; done)"
want="m595=would-alert land=landed short=landed other=landed local=would-alert rebased=landed young= role= self= uuid=would-alert sat= old= note= rev=seat revsha=seat seat=seat plan=seat code=would-alert noslug=would-alert pend=pending gone=would-alert topic=would-alert rew=rewritten nokey=would-alert twokey=would-alert md5=landed sha256=landed srctag=landed old48=would-alert prespawn=would-alert rew48=rewritten grcmd=landed "
[ "$rc" = 0 ] && [ "$v" = "$want" ] && [ ! -s "$T/calls.log" ] && [ ! -e "$ST/seen.tsv" ] &&
  pass "1. dry run: no sha (m-595's shape) and an unpushed sha would alert; a full, a 9-hex, another repo's and a rebased sha whose patch is on trunk (git cherry -) are landed; young, role seat, self-sent, other box, old and non-result skipped; a reviewer / seat / plan slug (live worktree or retired row, sha or not) is seat, a code slug or none alerts (also one whose topic only mentions seats); a sha on a live lane's review branch is pending, a gone lane's wip branch alerts; nothing sent" ||
  fail "1. dry run (rc $rc) got '$v' want '$want': $(cat "$T/o") // $(cat "$T/calls.log")"
[ "$(grep -c '^local	' "$T/o")" = 1 ] && grep -q '^uuid	.*no-sha$' "$T/o" &&
  pass "2. one row per msg_id (inbox + outbox copies); a UUID and an all-digit run id are not shas" || fail "2. dedupe / uuid: $(cat "$T/o")"
[ "$(awk -F'\t' '$1 == "md5" { print $4 }' "$T/o")" = "$LANDED" ] && grep -q '^OK done-claim-check: .* 2 rewritten,' "$T/o" &&
  pass "2b. SPL-2332: a 32-hex md5 and a token after an md5 label are no shas (only the landed sha is read); SPL-2327: the OK line counts the rewritten ones" ||
  fail "2b. md5 / rewritten count: $(cat "$T/o")"
[ "$(awk -F'\t' '$1 == "sha256" { print $4 }' "$T/o")" = "$LANDED" ] &&
  pass "2b2. SPL-5990: a token after a sha1 / sha256 / sha512 label (also sha256sum, sha1sum=, SHA-256:) is a file hash, no sha (only the landed sha is read)" ||
  fail "2b2. sha<N> label: $(cat "$T/o")"
# 2b2b. SPL-6150 (bug round 31 row 02, rc02): hash-describing words between a
# sha<N> label and its hex ("prefix", "first 12 hex") still mark a file hash;
# any other word ends the label ("sha256(git diff <sha> <sha>)" names both).
tok() { (cd "$PROJ_ROOT" && PROJ_PATH="$PROJ_ROOT" bash -c 'do_log() { :; }
  source src/bash/run/spl-done-claim-check.func.sh
  printf "%s\n" "$1" | spl_done_claim_tokens' _ "$1" 2>/dev/null); }
v="prefix=$(tok 'rc03.sh sha256 prefix `da931bbcc8d4`.') first12=$(tok 'rc01.sh 2488 B (`sha256sum` first 12 hex `a366e7466e55`).')"
v="$v label=$(tok 'rc02.sh sha256 `faa73d5664fe`.') gitsha=$(tok 'landed `9b680e7b5` on master.')"
v="$v diff=$(tok 'sha256(git diff cc13eac0b 5e137db43) equal.') and=$(tok 'sha256sum and git diff 5e137db43')"
v="$v digits=$(tok 'sha256 123456789012 9b680e7b5 landed') pdigits=$(tok 'sha256 prefix 123456789 9b680e7b5')"
[ "$v" = "prefix= first12= label= gitsha=9b680e7b5 diff=cc13eac0b 5e137db43 and=5e137db43 digits=9b680e7b5 pdigits=9b680e7b5" ] &&
  pass "2b2b. SPL-6150: 'sha256 prefix <hex>' and 'sha256sum first 12 hex <hex>' are file hashes, no sha; a plain sha256 label still is; a git sha, the shas in 'sha256(git diff <sha> <sha>)' and after 'sha256sum and git diff' are read; an all-digit hash is no count word, so the sha after it is read" ||
  fail "2b2b. sha<N> label + words: got '$v'"
[ "$(awk -F'\t' '$1 == "srctag" { print $4 }' "$T/o")" = "$LANDED" ] &&
  pass "2b3. SPL-6074: the hex of an image tag src-<hex> (spool-pdf:src-<hex>, a bare src-<hex>) is no sha (only the landed sha is read)" ||
  fail "2b3. src- image tag: $(cat "$T/o")"
[ "$(awk -F'\t' '$1 == "grcmd" { print $4 }' "$T/o")" = "$LANDED" ] &&
  pass "2c. SPL-2953: a run-on-box request id (gr-cmd-<hex>, gr-cmd-<hex>.zip, after a gr-cmd / request id / req label) is no sha (only the landed sha is read)" ||
  fail "2c. run-on-box request id: $(cat "$T/o")"

# 3. real run: one note per alert, to the lease holder as the lease names it
run DRY_RUN=0; rc=$?
[ "$rc" = 0 ] && [ "$(grep -c '^SEND' "$T/calls.log")" = 11 ] &&
  grep -q "^SEND c-002@sat done-claim-check done-claim check: m-595 result m595 (.*): names no sha (a commit sha is 9-12 or 40 hex digits, 8-digit forms are not read)" "$T/calls.log" &&
  grep -q "^SEND c-002@sat done-claim-check done-claim check: c-543 result local .*: sha $LOCAL not in the repository" "$T/calls.log" &&
  grep -q "^SEND c-002@sat done-claim-check done-claim check: c-571 result nokey .*: sha feedface0124 not an object in any repository (a pre-rebase sha?)$" "$T/calls.log" &&
  grep -q "c-572 result twokey .*: sha feedface0125 not an object in any repository" "$T/calls.log" &&
  ! grep -q "c-540\|c-541\|c-542\|a-551\|a-560\|c-561\|m-562\|c-565\|c-570\|c-573\|c-576\|c-578\|c-579" "$T/calls.log" && [ "$(wc -l <"$ST/seen.tsv")" = 25 ] &&
  [ "$(grep -c '	rewritten	' "$ST/seen.tsv")" = 2 ] &&
  [ "$(grep -c '	seat	' "$ST/seen.tsv")" = 4 ] && ! grep -q '^pend	' "$ST/seen.tsv" &&
  pass "3. DRY_RUN=0: one note per alerting message to the holder (lane, msg id, sha, 'not in the repository'); landed, seat and pending ones send none; all but the pending one go to the ledger; SPL-2327: a no-object sha with no trunk commit of its key, with two, with one older than 48 h or older than the lane's spawn alerts 'not an object in any repository (a pre-rebase sha?)'; one after the spawn (a longer key SPL-90011 is not SPL-9001) is rewritten, no note" ||
  fail "3. real run (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"

# 4. once per message: a second run sends nothing; only the pending one is judged again
run DRY_RUN=0; rc=$?
[ "$rc" = 0 ] && [ ! -s "$T/calls.log" ] && [ "$(grep -c '	' "$T/o")" = 1 ] && [ "$(verdict pend)" = pending ] &&
  pass "4. a judged message is never judged again (no second note); a pending one is" || fail "4. once (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"

# 4b. once the plan lane is gone from the registry, its pending sha alerts
: >"$SP/registry.tsv"
run DRY_RUN=0; rc=$?
[ "$rc" = 0 ] && [ "$(grep -c '^SEND' "$T/calls.log")" = 1 ] && grep -q "c-565 result pend .*: sha ${PLANSHA:0:9} on review branch origin/review/c-565-c002-radar-step4, not on master$" "$T/calls.log" &&
  pass "4b. the lane gone, the pending sha alerts once (SPL-3673: 'on review branch <name>, not on master')" || fail "4b. gone (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"

# 5. 15 min later the young one is due; a failed send is retried next run, not lost
NOW=$((NOW + 15 * 60))
run DRY_RUN=0 DONE_CLAIM_TO=c-009 SEND_FAIL=c-009; rc=$?
[ "$rc" = 1 ] && ! grep -q '^young' "$ST/seen.tsv" && pass "5. a failed send is rc 1 and stays out of the ledger" ||
  fail "5. failed send (rc $rc): $(cat "$T/o")"
run DRY_RUN=0 DONE_CLAIM_TO=c-009; rc=$?
[ "$rc" = 0 ] && grep -q '^SEND c-009 done-claim-check .*c-544 result young' "$T/calls.log" && [ "$(grep -c '^SEND' "$T/calls.log")" = 1 ] &&
  pass "6. after 15 min the young result alerts, once, retried after the failed send; DONE_CLAIM_TO overrides the holder" ||
  fail "6. young (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"

# 7. a repo that is not a clone is a FATAL, never an alert for every sha
msg c-002/inbox fresh c-550 c-002 20 "landed $LANDED"
run DRY_RUN=0 DONE_CLAIM_REPO_DIRS="$T/nope"; rc=$?
[ "$rc" = 1 ] && grep -q 'FATAL .*nope is not a git repo' "$T/o" && [ ! -s "$T/calls.log" ] &&
  pass "7. a missing clone refuses the run (no note)" || fail "7. missing repo (rc $rc): $(cat "$T/o")"

# 8. the cron row and its script
grep -qE '^done-claim-check +\| 2-59/5 \* \* \* \* +\| src/bash/scripts/done-claim-check-cron.sh +\|' "$PROJ_ROOT/cnf/box-crons/box-crons.manifest" &&
  [ -x "$PROJ_ROOT/src/bash/scripts/done-claim-check-cron.sh" ] && bash -n "$PROJ_ROOT/src/bash/scripts/done-claim-check-cron.sh" &&
  pass "8. the box-crons manifest runs done-claim-check-cron.sh every 5 min" || fail "8. cron row or script missing"

# 9. SPL-2338 (c-355's result 88580b2e, synthetic): a body with a sha line claims
# only that line's shas. A quoted unknown sha elsewhere raises nothing; an
# unlanded sha on the sha line alerts, though a landed one is quoted elsewhere;
# "sha: none" or no sha line reads every sha, as before (SPL-7639 round 3: a
# trunk sha beside an unknown one no longer clears it, nolabel alerts).
SP="$T/spool9"
msg c-002/archive quoted c-580 c-002 30 "**Landed, not live yet**

- **sha**: ${LANDED:0:9} \`fix(x, SPL-9101): a fix\`
- dry run: another lane's sha 9c0ffee12345 of another repo is quoted here"
msg c-002/archive unl c-581 c-002 30 "- sha: $LOCAL
- CI: wf 10 green on ${LANDED:0:9}"
msg c-002/archive none c-582 c-002 30 "sha: none
landed ${LANDED:0:9}"
msg c-002/archive nolabel c-583 c-002 30 "landed ${LANDED:0:9}, quoted 9c0ffee12345"
for l in c-583 c-584 c-585; do printf '%s\tclaude\t%%9\t%s\t-\n' "$l" "$T/wt/c-563" >>"$SP/registry.tsv"; done
run; rc=$?
v="$(for k in quoted unl none nolabel; do printf '%s=%s ' "$k" "$(verdict $k)"; done)"
[ "$rc" = 0 ] && [ "$v" = "quoted=landed unl=would-alert none=landed nolabel=would-alert " ] &&
  [ "$(awk -F'\t' '$1 == "nolabel" { print $4 }' "$T/o")" = "${LANDED:0:9} 9c0ffee12345" ] &&
  [ "$(awk -F'\t' '$1 == "quoted" { print $4 }' "$T/o")" = "${LANDED:0:9}" ] && [ "$(awk -F'\t' '$1 == "unl" { print $4 }' "$T/o")" = "$LOCAL" ] &&
  pass "9. SPL-2338: a landed sha on the sha line plus a quoted unknown sha on another line is landed; an unlanded sha on the sha line alerts (a landed sha elsewhere does not save it); 'sha: none' and no sha line read every sha (an unknown one beside a trunk sha still alerts, SPL-7639 r3)" ||
  fail "9. sha line (rc $rc) got '$v': $(cat "$T/o")"

# 10. SPL-2420 (c-578's csi-rel result bcee7e0b, synthetic): a customer repo of
# the cnf. Its clone has not fetched the landed sha; a second clone pushed it.
mkrepo cust
git clone -q "$T/cust.git" "$T/cust-push" 2>/dev/null
rg cust-push commit -q --allow-empty -m "customer fix" && lettered cust-push 12 "customer fix" && rg cust-push push -q origin HEAD:master
CUSTSHA=$(rg cust-push rev-parse HEAD)
rg cust-push commit -q --allow-empty -m "customer, never pushed" && lettered cust-push 12 "customer, never pushed"
CUSTLOCAL=$(rg cust-push rev-parse HEAD)
printf 'env:\n  box:\n    landed_repos:\n      - {name: cust-rel, src_dir: %s, trunk: master}\n      - {name: far-rel, src_dir: %s, box: box-b}\n' \
  "$T/cust" "$T/not-here" >"$T/cust.yaml"
msg c-002/archive cust c-584 c-002 30 "- sha: ${CUSTSHA:0:12} on csi-rel master"
msg c-002/archive custno c-585 c-002 30 "- sha: ${CUSTLOCAL:0:12} on csi-rel master"
! rg cust cat-file -e "$CUSTSHA^{commit}" 2>/dev/null && pass "10. control: the customer clone has not fetched the landed sha yet" ||
  fail "10. control: the customer clone already has $CUSTSHA"
run DONE_CLAIM_STATE_DIR="$T/st10" SPOOL_BOX_USER=; rc=$?
v="$(for k in cust custno; do printf '%s=%s ' "$k" "$(verdict $k)"; done)"
[ "$rc" = 0 ] && [ "$v" = "cust=would-alert custno=would-alert " ] &&
  pass "10. RED CONTROL with no cnf customer repo (the 10-17 gap) a customer sha alerts" || fail "10. no cnf (rc $rc) got '$v': $(cat "$T/o")"
run DONE_CLAIM_STATE_DIR="$T/st10" SPOOL_BOX_USER= LANE_LANDED_CNF="$T/cust.yaml"; rc=$?
v="$(for k in cust custno; do printf '%s=%s ' "$k" "$(verdict $k)"; done)"
[ "$rc" = 0 ] && [ "$v" = "cust=landed custno=would-alert " ] && [ "$(verdict quoted)" = landed ] && [ "$(verdict unl)" = would-alert ] &&
  pass "10. a sha on a cnf customer repo's fetched trunk is landed; a sha in no known repo's trunk still alerts; the csi-spl verdicts stand; a clone on another box is skipped" ||
  fail "10. cnf customer repo (rc $rc) got '$v': $(cat "$T/o")"
# SPL-4471: a GitHub-only row (no src_dir: its clone takes no git) has no
# clone to read. SPL-5248: it is read on GitHub; gh failing (the stub exits
# 1) makes a sha known nowhere "not checked", never an alert (case 25).
cp "$T/cust.yaml" "$T/cust-gh.yaml" && printf '      - {name: far-hub, github: example-org/far-hub, trunk: master}\n' >>"$T/cust-gh.yaml"
mkdir -p "$T/stub" && printf '#!/bin/sh\necho "gh $*" >>"%s"\nexit 1\n' "$T/gh10.log" >"$T/stub/gh" && chmod +x "$T/stub/gh"
run DONE_CLAIM_STATE_DIR="$T/st10" SPOOL_BOX_USER= LANE_LANDED_CNF="$T/cust-gh.yaml"; rc=$?
v="$(for k in cust custno; do printf '%s=%s ' "$k" "$(verdict $k)"; done)"
[ "$rc" = 0 ] && [ "$v" = "cust=landed custno=unchecked " ] && grep -q 'example-org/far-hub/branches/master' "$T/gh10.log" &&
  grep -q "^custno	.*not checked (far-hub on GitHub (example-org/far-hub) not read (gh failed)): ${CUSTLOCAL:0:12}" "$T/o" &&
  pass "10. a GitHub-only cnf row is read on GitHub; gh failing, a sha known nowhere is not checked (the reason in the row), the customer verdict stands" ||
  fail "10. GitHub-only row (rc $rc) got '$v', gh calls: $(cat "$T/gh10.log" 2>/dev/null): $(cat "$T/o")"
rm -f "$T/stub/gh"

# 11. SPL-2560 (c-461's result 05089b84, synthetic): a body with no sha line
# quotes the refs/notes/release-notes commit next to its code sha. A second
# clone adds the note and pushes the notes ref; the checked clone has never
# fetched it. The notes commit is no claim; the code sha alone is judged.
SP="$T/spool11"
git clone -q "$T/spl.git" "$T/spl-notes" 2>/dev/null
for i in $(seq 1 50); do
  rg spl-notes notes --ref=release-notes add -f -m "Lay-What: a fix $i" HEAD 2>/dev/null
  [[ "$(rg spl-notes rev-parse refs/notes/release-notes | cut -c1-9)" =~ [a-f] ]] && break
done
rg spl-notes push -q origin refs/notes/release-notes
NOTESHA=$(rg spl-notes rev-parse refs/notes/release-notes)
msg c-002/archive notes c-586 c-002 30 "Landed ${LANDED:0:9} fix(orc). Gates: green; notes added since as \`refs/notes/release-notes\` ${NOTESHA:0:9}"
msg c-002/archive notesonly c-587 c-002 30 "notes added as ${NOTESHA:0:9}"
! rg spl cat-file -e "$NOTESHA^{object}" 2>/dev/null && pass "11. control: the checked clone has not fetched the notes commit" ||
  fail "11. control: the checked clone already has $NOTESHA"
run DONE_CLAIM_STATE_DIR="$T/st11"; rc=$?
v="$(for k in notes notesonly; do printf '%s=%s ' "$k" "$(verdict $k)"; done)"
[ "$rc" = 0 ] && [ "$v" = "notes=landed notesonly=would-alert " ] &&
  [ "$(awk -F'\t' '$1 == "notes" { print $4 }' "$T/o")" = "${LANDED:0:9}" ] &&
  grep -q '^notesonly	.*no-sha$' "$T/o" && ! rg spl rev-parse -q --verify refs/notes/release-notes >/dev/null &&
  pass "11. SPL-2560: a commit on origin's refs/notes/* is no claim (fetched to a private ref, the local notes refs untouched): the code sha beside it is landed; a body citing only a notes commit reads as no sha" ||
  fail "11. notes ref (rc $rc) got '$v': $(cat "$T/o")"

# 12. SPL-2706 (c-597's result 475cfaaa, synthetic): "sha: 704617890" named an
# all-digit 9-char prefix of a trunk commit and read as no sha. A trunk commit
# amended until its 9-char prefix is all digits (~1.5% of hashes).
SP="$T/spool12"
rg spl commit -q --allow-empty -m "digit sha"
for i in $(seq 1 3000); do
  [[ "$(rg spl rev-parse HEAD | cut -c1-9)" =~ ^[0-9]{9}$ ]] && break
  rg spl commit -q --amend --allow-empty -m "digit sha $i"
done
DIG=$(rg spl rev-parse HEAD)
rg spl push -q origin HEAD:master
msg c-002/archive digit c-597 c-002 30 "- sha: ${DIG:0:9}"
msg c-002/archive digitno c-598 c-002 30 "- sha: 123456789 (run id)"
[[ "${DIG:0:9}" =~ ^[0-9]{9}$ && "$(rg spl cat-file -t 123456789 2>/dev/null)" != commit ]] &&
  pass "12. control: ${DIG:0:9} is an all-digit trunk prefix, 123456789 no commit" || fail "12. control: fixture ${DIG:0:9}"
run DONE_CLAIM_STATE_DIR="$T/st12"; rc=$?
v="$(for k in digit digitno; do printf '%s=%s ' "$k" "$(verdict $k)"; done)"
[ "$rc" = 0 ] && [ "$v" = "digit=landed digitno=would-alert " ] &&
  [ "$(awk -F'\t' '$1 == "digit" { print $4 }' "$T/o")" = "${DIG:0:9}" ] && grep -q '^digitno	.*no-sha$' "$T/o" &&
  pass "12. SPL-2706: an all-digit short sha of a trunk commit is landed; a 9-digit number that is no commit is still no sha" ||
  fail "12. all-digit sha (rc $rc) got '$v': $(cat "$T/o")"

# 13. c-734's result e7f096f6 (synthetic): "do_check_pre_push all PASS (tree
# cefedf318)" beside its landed done sha. A tree, a blob, and a tag of a tree
# are git objects but no commit: no claim. The landed sha alone is judged.
SP="$T/spool13"
TREE=$(rg spl rev-parse "$REVIEW^{tree}")
BLOB=$(rg spl rev-parse "$REVIEW:f")
for i in $(seq 1 50); do
  rg spl tag -f -a treetag -m "tree tag $i" "$TREE" >/dev/null
  [[ "$(rg spl rev-parse refs/tags/treetag | cut -c1-9)" =~ [a-f] ]] && break
done
TTAG=$(rg spl rev-parse refs/tags/treetag)
msg c-002/archive tree c-599 c-002 30 "done ${LANDED:0:9}, do_check_pre_push all PASS (tree ${TREE:0:9}), blob ${BLOB:0:9}, tag ${TTAG:0:9}"
msg c-002/archive treeonly c-600 c-002 30 "do_check_pre_push all PASS (tree ${TREE:0:9})"
[[ "$(rg spl cat-file -t "${TREE:0:9}")/$(rg spl cat-file -t "${BLOB:0:9}")/$(rg spl cat-file -t "${TTAG:0:9}")" == tree/blob/tag &&
  "${TREE:0:9}${BLOB:0:9}${TTAG:0:9}" =~ [a-f] ]] &&
  pass "13. control: ${TREE:0:9} is a tree, ${BLOB:0:9} a blob, ${TTAG:0:9} a tag of a tree" || fail "13. control: fixture"
run DONE_CLAIM_STATE_DIR="$T/st13"; rc=$?
v="$(for k in tree treeonly; do printf '%s=%s ' "$k" "$(verdict $k)"; done)"
[ "$rc" = 0 ] && [ "$v" = "tree=landed treeonly=would-alert " ] &&
  [ "$(awk -F'\t' '$1 == "tree" { print $4 }' "$T/o")" = "${LANDED:0:9}" ] && grep -q '^treeonly	.*no-sha$' "$T/o" &&
  pass "13. a tree, a blob or a tag of a tree beside a landed sha is no claim: landed; a body citing only a tree id reads as no sha" ||
  fail "13. tree / blob id (rc $rc) got '$v': $(cat "$T/o")"

# 14. SPL-2838 (m-744's results 5e2d8ef2, b99548a9, synthetic): an R7 reviewer
# checks the reviewed sha out detached, so its worktree lists no branch and its
# retired workdirs row has an empty branch. The spawn's own local branch
# <id>-<slug> still names the slug: a reviewer one is seat; a code one, or a
# lane with no branch at all, is judged as before.
SP="$T/spool14"
rg spl fetch -q origin
rg spl worktree add -q -b m-744-c002-r17-mistral-r7-reviewer "$T/wt/m-744" origin/master 2>/dev/null
rg wt/m-744 checkout -q --detach && rg wt/m-744 commit -q --allow-empty -m "reviewed, never pushed" && lettered wt/m-744 40 "reviewed"
DET=$(rg wt/m-744 rev-parse HEAD)
rg spl worktree add -q -b c-745-c002-fix-other "$T/wt/c-745" origin/master 2>/dev/null
git -C "$T/wt/c-745" checkout -q --detach "$DET"
rg spl branch -q m-747-c002-r17-agy-r7-review-spl-9001 "$DET"
rg spl worktree add -q --detach "$T/wt/c-748" "$DET" 2>/dev/null
mkdir -p "$SP"
printf '# path\tkind\tagent\tbox\tbranch\tfinished_at\n%s\n' "$T/wt/m-747	worktree	m-747	box-a		$(iso "$NOW")" >"$SP/workdirs.tsv"
msg c-002/archive detrev m-744 c-002 30 "review of $DET: PASS"
msg c-002/archive detcode c-745 c-002 30 "done $DET"
msg c-002/archive retrev m-747 c-002 30 "review of $DET: PASS"
msg c-002/archive nobranch c-748 c-002 30 "done $DET"
[[ "$(git -C "$T/wt/m-744" worktree list --porcelain | grep -A3 "^worktree $T/wt/m-744\$" | grep -c '^detached')" = 1 ]] &&
  pass "14. control: m-744's worktree is a detached HEAD (no branch line)" || fail "14. control: fixture"
run DONE_CLAIM_STATE_DIR="$T/st14"; rc=$?
v="$(for k in detrev detcode retrev nobranch; do printf '%s=%s ' "$k" "$(verdict $k)"; done)"
[ "$rc" = 0 ] && [ "$v" = "detrev=seat detcode=would-alert retrev=seat nobranch=would-alert " ] &&
  pass "14. a detached-HEAD lane keeps the slug of its spawn branch: a live or retired reviewer is seat; a code slug or no branch at all still alerts" ||
  fail "14. detached reviewer (rc $rc) got '$v': $(cat "$T/o")"


# 15. SPL-2916 (the other box's m-120, results f6471a6c, 6e992de7, d0a3f930, synthetic): an
# R7 reviewer whose id was used before by a code lane. Its body starts with the
# R7 line (`review: <id>@<box> <vendor> PASS <sha> ...`) naming the reviewed
# branch sha, by design not on trunk. The seat decision reads the id's LATEST
# slug: a live worktree's branch; for a detached live worktree the newest local
# <id>-<slug> branch; with no live worktree the newest retired workdirs row.
SP="$T/spool15"
mkdir -p "$SP"
rg spl fetch -q origin
OLD=$((NOW - 86400))
UNL=$(rg spl commit-tree -p origin/master -m "the reviewed branch, never on trunk" "origin/master^{tree}")
for b in m-790-c002-fix-code m-791-c002-fix-code m-792-c002-fix-code m-794-c002-r7-reviewer; do
  rg spl branch -q "$b" "$(GIT_COMMITTER_DATE="@$OLD" rg spl commit-tree -p origin/master -m "old $b" "origin/master^{tree}")"
done
rg spl worktree add -q -b m-790-c001-bug-round-3-mistral-r7-reviewer "$T/wt/m-790" origin/master 2>/dev/null
rg spl worktree add -q -b m-791-c001-bug-round-3-mistral-r7-reviewer "$T/wt/m-791" origin/master 2>/dev/null
git -C "$T/wt/m-791" checkout -q --detach "$UNL"
rg spl worktree add -q -b m-794-c002-fix-later "$T/wt/m-794" origin/master 2>/dev/null
printf '# path\tkind\tagent\tbox\tbranch\tfinished_at\n%s\n%s\n%s\n%s\n%s\n' \
  "$T/wt/m-790	worktree	m-790	box-a	m-790-c002-fix-code	$(iso "$OLD")" \
  "$T/wt/m-792	worktree	m-792	box-a	m-792-c002-fix-code	$(iso "$OLD")" \
  "$T/wt/m-792	worktree	m-792	box-a	m-792-c001-bug-round-3-mistral-r7-reviewer	$(iso $((NOW - 600)))" \
  "$T/wt/m-793	worktree	m-793	box-a	m-793-c001-old-r7-reviewer	$(iso "$OLD")" \
  "$T/wt/m-793	worktree	m-793	box-a	m-793-c002-fix-code	$(iso $((NOW - 600)))" >"$SP/workdirs.tsv"
R7="ran: bash x.tst.sh | read: 3 PASS | log: m-790@box-a:/path/journal.jsonl"
msg c-002/archive r7live m-790 c-002 30 "review: m-790@box-a mistral PASS $UNL $R7"
msg c-002/archive r7nosha m-790 c-002 30 "sent back, nothing to land"
msg c-002/archive r7det m-791 c-002 30 "done $UNL"
msg c-002/archive r7ret m-792 c-002 30 "review of $UNL: PASS"
msg c-002/archive r7line c-795 c-002 30 "review: c-795@box-a claude FAIL $UNL $R7"
msg c-002/archive codenew m-793 c-002 30 "done $UNL"
msg c-002/archive codelive m-794 c-002 30 "done $UNL"
msg c-002/archive r7later c-796 c-002 30 "landed $UNL
review: c-796@box-a claude PASS $UNL $R7"
[[ "$(rg spl log -1 --format=%ct m-791-c002-fix-code)" -lt "$(rg spl log -1 --format=%ct m-791-c001-bug-round-3-mistral-r7-reviewer)" ]] &&
  ! rg spl merge-base --is-ancestor "$UNL" origin/master &&
  pass "15. control: the reviewed sha is on no trunk; the recycled ids' old code branches are older than their reviewer branches" || fail "15. control: fixture dates"
run DONE_CLAIM_STATE_DIR="$T/st15"; rc=$?
v="$(for k in r7live r7nosha r7det r7ret r7line codenew codelive r7later; do printf '%s=%s ' "$k" "$(verdict $k)"; done)"
[ "$rc" = 0 ] && [ "$v" = "r7live=seat r7nosha=seat r7det=seat r7ret=seat r7line=seat codenew=would-alert codelive=would-alert r7later=would-alert " ] &&
  pass "15. SPL-2916: a recycled id is judged by its latest slug (a live reviewer worktree, on a branch or detached, or the newest retired reviewer row beats an older code slug: seat, sha or not); a body whose first line is an R7 review line is seat whatever the slug; a newest code slug, a live code worktree over an older reviewer branch, and an R7 line below a landing claim still alert" ||
  fail "15. recycled reviewer id / R7 line (rc $rc) got '$v': $(cat "$T/o")"

# 16. SPL-2930 (c-179's result, sha a486355b0, and c-189's own repo,
# 10-22, synthetic): a lane whose worktree is a clone of a repo that is not
# csi-spl and not in the cnf's landed_repos. Its trunk carries the claimed sha.
# A second lane's repo cannot be fetched (its origin is gone, as an https
# origin with no credential): it is judged on its last fetched trunk.
SP="$T/spool16"
mkdir -p "$SP"
mkrepo own
rg own commit -q --allow-empty -m "own fix" && lettered own 12 "own fix" && rg own push -q origin HEAD:master
OWNSHA=$(rg own rev-parse HEAD)
rg own worktree add -q -b c-801-c001-fix-own "$T/wt/c-801" origin/master 2>/dev/null
mkrepo nof
rg nof commit -q --allow-empty -m "nof fix" && lettered nof 12 "nof fix" && rg nof push -q origin HEAD:master
NOFSHA=$(rg nof rev-parse HEAD)
rg nof commit -q --allow-empty -m "nof, never pushed" && lettered nof 12 "nof, never pushed"
NOFLOCAL=$(rg nof rev-parse HEAD)
rg nof worktree add -q --detach "$T/wt/m-802" "$NOFLOCAL" 2>/dev/null
rg nof remote set-url origin "$T/gone.git"
msg c-002/archive own c-801 c-002 30 "- sha: ${OWNSHA:0:12}"
msg c-002/archive nof m-802 c-002 30 "- sha: ${NOFSHA:0:12}"
msg c-002/archive noflocal m-802 c-002 25 "- sha: ${NOFLOCAL:0:12}"
! rg spl cat-file -e "$OWNSHA^{object}" 2>/dev/null && ! rg other cat-file -e "$OWNSHA^{object}" 2>/dev/null &&
  ! rg nof fetch -q origin 2>/dev/null &&
  pass "16. control: the own repo's sha is in neither checked repo; the second own repo's fetch fails" || fail "16. control: fixture"
run DONE_CLAIM_STATE_DIR="$T/st16"; rc=$?
v="$(for k in own nof noflocal; do printf '%s=%s ' "$k" "$(verdict $k)"; done)"
[ "$rc" = 0 ] && [ "$v" = "own=unchecked nof=unchecked noflocal=unchecked " ] &&
  [ "$(grep -c '	not checked (own repo not found' "$T/o")" = 3 ] &&
  pass "16. with the lanes' worktrees unknown (the 10-22 gap) a sha of the lane's own repo is not checked (SPL-3020: that repo was never read), no alert" ||
  fail "16. no worktree (rc $rc) got '$v': $(cat "$T/o")"
printf 'c-801\tclaude\t%%1\t%s\t20261022T000000Z\n' "$T/wt/c-801" >"$SP/registry.tsv"
printf '# path\tkind\tagent\tbox\tbranch\tfinished_at\n%s\n%s\n' \
  "$T/wt/m-802	worktree	m-802	box-a		$(iso "$NOW")" \
  "$T/wt/m-802-old	worktree	m-802	box-a	m-802-c001-old	$(iso "$OLD")" >"$SP/workdirs.tsv"
run DONE_CLAIM_STATE_DIR="$T/st16"; rc=$?
v="$(for k in own nof noflocal; do printf '%s=%s ' "$k" "$(verdict $k)"; done)"
[ "$rc" = 0 ] && [ "$v" = "own=landed nof=landed noflocal=unchecked " ] &&
  [ "$(awk -F'\t' '$1 == "own" { print NF }' "$T/o")" = 4 ] &&
  [ "$(awk -F'\t' '$1 == "nof" || $1 == "noflocal"' "$T/o" | grep -c "[	 ]own repo $T/nof not fetched, judged on its last fetched origin/master$")" = 2 ] &&
  grep -q "WARN git fetch origin failed in $T/nof (m-802's own repo)" "$T/o" &&
  grep -q "^noflocal	m-802	unchecked	${NOFLOCAL:0:12}	not checked (git fetch failed in $T/nof): " "$T/o" &&
  pass "16. a sha on the trunk of the lane's own repo (registry worktree) is landed; a retired lane's repo whose fetch fails is judged on its last fetched trunk (landed) and the row says so; a sha off that stale trunk is not checked (SPL-3020, alert 5bc7078d)" ||
  fail "16. own repo (rc $rc) got '$v': $(cat "$T/o")"
run DRY_RUN=0 DONE_CLAIM_TO=c-009 DONE_CLAIM_STATE_DIR="$T/st16"; rc=$?
[ "$rc" = 0 ] && [ ! -s "$T/calls.log" ] && ! grep -q '^noflocal	' "$T/st16/seen.tsv" && grep -q '^nof	m-802	landed' "$T/o" &&
  pass "16. DRY_RUN=0: the sha off the unfetched own repo's stale trunk sends no note and stays out of the ledger (SPL-3020; it was ONE 'not in the repository' note before)" ||
  fail "16. note (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"

# 17. SPL-3020 (alerts 5bc7078d and 2d6c1619, 10-23, synthetic): a sha the
# check could not judge is "not checked (<why>)", never "not in the
# repository". (a) The lane's own repo cannot fetch and the sha is only on its
# newer origin; a lane whose repo was never scanned. (b) A repo whose trunk is
# LOCAL by design (never pushed from this box: `git config spool.localTrunk
# <branch>` in that clone) is judged on that local branch. (c) A sha absent
# from a repo read fresh still alerts.
SP="$T/spool17"
mkdir -p "$SP"
mkrepo fa
git clone -q "$T/fa.git" "$T/fa-push" 2>/dev/null
rg fa-push commit -q --allow-empty -m "fa newer" && lettered fa-push 12 "fa newer" && rg fa-push push -q origin HEAD:master
FANEW=$(rg fa-push rev-parse HEAD)
rg fa worktree add -q -b c-811-c001-fix-fa "$T/wt/c-811" origin/master 2>/dev/null
rg fa remote set-url origin "$T/gone17.git"
mkrepo lt
rg lt commit -q --allow-empty -m "local trunk only" && lettered lt 12 "local trunk only"
LTSHA=$(rg lt rev-parse HEAD)
rg lt checkout -q -b side && rg lt commit -q --allow-empty -m "side, not on the local trunk" && lettered lt 12 "side"
LTSIDE=$(rg lt rev-parse HEAD)
rg lt checkout -q master
rg lt worktree add -q --detach "$T/wt/c-812" "$LTSHA" 2>/dev/null
mkrepo fr
rg fr commit -q --allow-empty -m "fresh, never pushed" && lettered fr 12 "fresh, never pushed"
FRLOCAL=$(rg fr rev-parse HEAD)
rg fr worktree add -q --detach "$T/wt/c-813" "$FRLOCAL" 2>/dev/null
printf 'c-811\tclaude\t%%1\t%s\t-\nc-812\tclaude\t%%2\t%s\t-\nc-813\tclaude\t%%3\t%s\t-\n' "$T/wt/c-811" "$T/wt/c-812" "$T/wt/c-813" >"$SP/registry.tsv"
msg c-002/archive fanew c-811 c-002 30 "- sha: ${FANEW:0:12}"
msg c-002/archive ltsha c-812 c-002 30 "- sha: ${LTSHA:0:12}"
msg c-002/archive ltside c-812 c-002 25 "- sha: ${LTSIDE:0:12}"
msg c-002/archive frlocal c-813 c-002 30 "- sha: ${FRLOCAL:0:12}"
msg c-002/archive nolane c-814 c-002 30 "- sha: ${FANEW:0:12}"
! rg fa cat-file -e "$FANEW^{object}" 2>/dev/null && ! rg fa fetch -q origin 2>/dev/null &&
  ! rg lt merge-base --is-ancestor "$LTSHA" origin/master && rg lt merge-base --is-ancestor "$LTSHA" master &&
  pass "17. control: the fa clone cannot fetch and lacks its origin's newer sha; lt's sha is on its local master, not on origin/master" ||
  fail "17. control: fixture"
git -C "$T/lt" config spool.localTrunk master
run DONE_CLAIM_STATE_DIR="$T/st17"; rc=$?
v="$(for k in fanew ltsha ltside frlocal nolane; do printf '%s=%s ' "$k" "$(verdict $k)"; done)"
[ "$rc" = 0 ] && [ "$v" = "fanew=unchecked ltsha=landed ltside=would-alert frlocal=would-alert nolane=unchecked " ] &&
  grep -q "^fanew	c-811	unchecked	${FANEW:0:12}	.*not checked (.*git fetch failed in $T/fa" "$T/o" &&
  grep -q "^nolane	c-814	unchecked	${FANEW:0:12}	not checked (.*own repo not found" "$T/o" &&
  grep -q '^OK done-claim-check: 1 landed, .* 2 not checked, 2 would alert' "$T/o" &&
  pass "17. (a) a sha whose candidate repo failed its fetch, or whose lane's repo was never scanned, is 'not checked (<why>)'; (b) a local-trunk repo's sha on its local master is landed, one off it alerts; (c) a sha absent from a repo read fresh alerts" ||
  fail "17. not checked / local trunk (rc $rc) got '$v': $(cat "$T/o")"
run DRY_RUN=0 DONE_CLAIM_TO=c-009 DONE_CLAIM_STATE_DIR="$T/st17"; rc=$?
[ "$rc" = 0 ] && [ "$(grep -c '^SEND' "$T/calls.log")" = 2 ] &&
  grep -q "^SEND c-009 done-claim-check done-claim check: c-812 result ltside .*: sha ${LTSIDE:0:12} not in the repository$" "$T/calls.log" &&
  grep -q "^SEND c-009 done-claim-check done-claim check: c-813 result frlocal .*: sha ${FRLOCAL:0:12} not in the repository$" "$T/calls.log" &&
  ! grep -q "c-811\|c-814" "$T/calls.log" && ! grep -q "^fanew	\|^nolane	" "$T/st17/seen.tsv" &&
  pass "17. DRY_RUN=0: no note and no ledger row for a not-checked sha (judged again next run); the fresh-repo and off-trunk shas each alert once" ||
  fail "17. note (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"

# 18. SPL-3116 (msg b494ec3c: 4 of 4 notes 20:25-20:45Z 10-23 were false,
# c-912/c-913/c-915's review requests 5dd951765, e829b0e06, 2f285d74e,
# 82b3db2ac, synthetic): a sha on origin/review/<topic>-... with no lane id is
# the sending lane's, pending while it is in registry.tsv. A retired sender with
# the same shape, a live sender whose sha is on another (retired) id's branch,
# and a live sender's sha on no branch still alert.
SP="$T/spool18"
mkdir -p "$SP"
rg spl fetch -q origin
# park <msg> <branch>: a commit off trunk, pushed to origin's <branch> only; its
# 9-char prefix holds a letter (as lettered).
park() {
  local c i
  for i in $(seq 1 50); do
    c=$(rg spl commit-tree -p origin/master -m "$1 $i" "origin/master^{tree}")
    [[ "${c:0:9}" =~ [a-f] ]] && break
  done
  rg spl push -q origin "$c:refs/heads/$2" && echo "$c"
}
T21=$(park "s107 T021" review/s107-v2-t021)
T20=$(park "s107 T020" review/s107-v2-t020)
T20X=$(park "s107 T020 expand" review/s107-v2-t020-expand)
T22=$(park "s107 T022" wip/s107-v2-t022)
R21=$(park "retired T021" review/s107-v2-r021)
OID=$(park "another id's review" review/c-899-c002-other)
for i in $(seq 1 50); do
  NOB=$(rg spl commit-tree -p origin/master -m "on no branch $i" "origin/master^{tree}")
  [[ "${NOB:0:9}" =~ [a-f] ]] && break
done
rg spl fetch -q origin
for l in c-821 c-822 c-823 c-825 c-826; do printf '%s\tclaude\t%%9\t%s\t-\n' "$l" "$T/wt/c-563" >>"$SP/registry.tsv"; done
msg c-002/archive rq21 c-821 c-002 30 "review request: ${T21:0:9} on review/s107-v2-t021"
msg c-002/archive rq20 c-822 c-002 30 "review request: ${T20:0:9} and ${T20X:0:9}"
msg c-002/archive rq22 c-823 c-002 30 "- sha: ${T22:0:9} (wip)"
msg c-002/archive rqret c-824 c-002 30 "review request: ${R21:0:9}"
msg c-002/archive rqoid c-825 c-002 30 "review request: ${OID:0:9}"
msg c-002/archive rqnob c-826 c-002 30 "done ${NOB:0:9}"
[[ "$(rg spl branch -r --contains "$T21" --format='%(refname:short)')" == origin/review/s107-v2-t021 ]] &&
  ! rg spl merge-base --is-ancestor "$T21" origin/master && [ -z "$(rg spl branch -r --contains "$NOB")" ] &&
  pass "18. control: ${T21:0:9} sits only on origin/review/s107-v2-t021 (no lane id), ${NOB:0:9} on no branch" ||
  fail "18. control: fixture"
run DONE_CLAIM_STATE_DIR="$T/st18"; rc=$?
v="$(for k in rq21 rq20 rq22 rqret rqoid rqnob; do printf '%s=%s ' "$k" "$(verdict $k)"; done)"
[ "$rc" = 0 ] && [ "$v" = "rq21=pending rq20=pending rq22=pending rqret=would-alert rqoid=would-alert rqnob=would-alert " ] &&
  pass "18. SPL-3116: a live lane's sha on origin/review/<topic> or origin/wip/<topic> (no lane id) is pending (the four-sha shape, two shas in one body too); a retired sender's, one on another id's branch, and one on no branch still alert" ||
  fail "18. review branch without the lane id (rc $rc) got '$v': $(cat "$T/o")"
run DRY_RUN=0 DONE_CLAIM_TO=c-009 DONE_CLAIM_STATE_DIR="$T/st18"; rc=$?
[ "$rc" = 0 ] && [ "$(grep -c '^SEND' "$T/calls.log")" = 3 ] && ! grep -q 'c-821\|c-822\|c-823' "$T/calls.log" &&
  grep -q "c-824 result rqret .*: sha ${R21:0:9} on review branch origin/review/s107-v2-r021, not on master$" "$T/calls.log" &&
  ! grep -q '^rq21	\|^rq20	\|^rq22	' "$T/st18/seen.tsv" &&
  pass "18. DRY_RUN=0: no note and no ledger row for the pending review requests; the three others alert once" ||
  fail "18. note (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"
: >"$SP/registry.tsv"
run DRY_RUN=0 DONE_CLAIM_TO=c-009 DONE_CLAIM_STATE_DIR="$T/st18"; rc=$?
[ "$rc" = 0 ] && [ "$(grep -c '^SEND' "$T/calls.log")" = 3 ] && grep -q "c-822 result rq20 .*: sha ${T20:0:9} on review branch origin/review/s107-v2-t020, not on master; sha ${T20X:0:9} on review branch origin/review/s107-v2-t020-expand, not on master$" "$T/calls.log" &&
  pass "18. the lanes retired, their review-branch shas alert once" || fail "18. retired (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"

# 19. SPL-3261 (notes 68215ba2 and d72ab6e0, 10-24; bug round 9 row 01,
# fixtures of reviewer c-962, synthetic): A = a-709's shape, a retired R7
# reviewer whose last branch is <id>-rotate, its R7 line nested below "##
# Result"; A0 the same with its reviewer slug; R a rotate SUFFIX on a reviewer
# slug; R2 a rotate row over an older local reviewer branch; B c-913's
# 12472906 layout ("- Landed: <sha9>", "Range-diff, reviewed <rev9> vs landed
# <sha9>"); B2 "Landed sha:" + "range-diff:" lines; B3 a FALSE claim, a
# Landed line plus the lane's own unlanded sha on a range-diff line (the
# accepted cost of the Landed rule); C a retired code-slug reviewer citing the
# sha on origin/review/<topic> of a live author whose branch ends in -<topic>.
SP="$T/spool19"
mkdir -p "$SP/c-002/archive"
mkrepo rr
rg rr checkout -q -b rv origin/master && echo a >"$T/rr/x" && rg rr add x && rg rr commit -q -m "feat(rdb, SPL-9102): t021 (rdb 0215)" && lettered rr 9 rv
REV2=$(rg rr rev-parse HEAD) && rg rr push -q origin HEAD:refs/heads/review/s107-v2-t021
rg rr checkout -q master && echo b >"$T/rr/x" && rg rr add x && rg rr commit -q -m "feat(rdb, SPL-9102): t021 (rdb 0216)" && lettered rr 9 landed
LAND19=$(rg rr rev-parse HEAD) && rg rr push -q origin HEAD:master
rg rr checkout -q -b r4 origin/master && rg rr commit -q --allow-empty -m "r19-04 decompose" && lettered rr 9 r4
REV4=$(rg rr rev-parse HEAD) && rg rr push -q origin HEAD:refs/heads/review/r19-04-wui-decompose-message-card-pointer
rg rr checkout -q -b r5 origin/master && rg rr commit -q --allow-empty -m "unlanded code of the sender" && lettered rr 9 r5
UNL19=$(rg rr rev-parse HEAD) && rg rr push -q origin HEAD:refs/heads/review/b3-topic
rg rr checkout -q master
for b in a-709-c002-r19-reviewer-agy a-709-rotate a-713-c002-r19-reviewer-agy; do rg rr branch -q "$b" origin/master; done
rg rr worktree add -q -b c-906-c296-r19-04-wui-decompose-message-card-pointer "$T/wt/c-906" origin/master 2>/dev/null
# m19 <id> <from> <body>: one result in c-002's archive, 30 min old.
m19() { msg c-002/archive "$1" "$2" c-002 30 "$3"; }
R7="review: a-709@box-b agy PASS $REV4 ran: x | read: y | log: a-709@box-b:/x/transcript.jsonl"
m19 A a-709 "## Result: R7 review round 19 rows 01, 02, 03, 04 complete (SPL-9139)

Reviewed all 4 rows.

- **r19-04** (SPL-9091, \`$REV4\`, author c-906@box-a): PASS sent to c-906.
  - Review line:
    \`$R7\`"
m19 A0 a-710 "## Result: R7 review done

- **r19-04** (\`$REV4\`): PASS
    \`${R7//a-709/a-710}\`"
m19 R a-711 "Reviewed r19-04 ${REV4:0:9}: PASS, sent to c-906"
m19 R2 a-713 "Reviewed r19-04 ${REV4:0:9}: PASS, sent to c-906"
m19 B c-913 "**Live**: s107-v2 T021, people and plan tables (SPL-9102), slot 1.

- Landed: ${LAND19:0:9} on origin/master at 00:49Z (\`git-fetch-fresh.sh --landed\` rc 0).

Range-diff, reviewed ${REV2:0:9} vs landed ${LAND19:0:9} (\`git range-diff ${REV2:0:9}~1..${REV2:0:9} ${LAND19:0:9}~1..${LAND19:0:9}\`):
- rename only."
m19 B2 c-914 "**Live**: t021.

Landed sha: ${LAND19:0:9}
range-diff: reviewed ${REV2:0:9} vs landed ${LAND19:0:9}"
m19 B3 c-915 "**Live**: my fix.

Landed sha: ${LAND19:0:9}
1:  ${UNL19:0:9} = 1:  ${UNL19:0:9} fix(x): the fix"
m19 C a-712 "Reviewed r19-04 ${REV4:0:9}: PASS, sent to c-906"
printf '# path\tkind\tagent\tbox\tbranch\tfinished_at\n' >"$SP/workdirs.tsv"
for r in "a-709	a-709-rotate" "a-710	a-710-c002-r19-reviewer-agy" "a-711	a-711-c002-x-reviewer-agy-rotate" "a-713	a-713-rotate" \
  "c-913	c-913-c002-s107-v2-t021" "c-914	c-914-c002-t021" "c-915	c-915-c002-fix" "a-712	a-712-c002-code"; do
  printf '%s\tworktree\t%s\tbox-a\t%s\t%s\n' "$T/wt/${r%%	*}" "${r%%	*}" "${r#*	}" "$(iso "$NOW")" >>"$SP/workdirs.tsv"
done
printf 'c-906\tclaude\t%%1\t%s\t20261024T000000Z\n' "$T/wt/c-906" >"$SP/registry.tsv"
! rg rr merge-base --is-ancestor "$REV2" origin/master && ! rg rr merge-base --is-ancestor "$REV4" origin/master &&
  [[ "$(rg rr branch -r --contains "$REV4" --format='%(refname:short)')" == origin/review/r19-04-wui-decompose-message-card-pointer ]] &&
  pass "19. control: the reviewed shas ${REV2:0:9} and ${REV4:0:9} are on review branches only, ${REV4:0:9} on one with no lane id" ||
  fail "19. control: fixture"
k19="A A0 R R2 B B2 B3 C"
run DONE_CLAIM_REPO_DIRS="$T/rr" DONE_CLAIM_STATE_DIR="$T/st19"; rc=$?
v="$(for k in $k19; do printf '%s=%s ' "$k" "$(verdict $k)"; done)"
[ "$rc" = 0 ] && [ "$v" = "A=seat A0=seat R=pending R2=seat B=landed B2=landed B3=landed C=pending " ] &&
  [ "$(awk -F'\t' '$1 == "B" { print $4 }' "$T/o")" = "${LAND19:0:9}" ] &&
  grep -q '^OK done-claim-check: 3 landed, 0 rewritten, 3 seat, 2 pending, 0 not checked, 0 would alert' "$T/o" &&
  pass "19. SPL-3261: a rotation branch <id>-rotate[-N] is no slug (a retired reviewer keeps its reviewer slug from its local branch: seat); a reviewer citing its live author's sha on origin/review/<topic> is pending (the author's branch ends in -<topic>); a Landed: / Landed sha: line is the claim ahead of the range-diff's reviewed sha (c-913's 12472906 shape: landed)" ||
  fail "19. rotation / review topic / Landed line (rc $rc) got '$v': $(cat "$T/o")"
run DRY_RUN=0 DONE_CLAIM_TO=c-009 DONE_CLAIM_REPO_DIRS="$T/rr" DONE_CLAIM_STATE_DIR="$T/st19"; rc=$?
[ "$rc" = 0 ] && [ ! -s "$T/calls.log" ] && ! grep -q '^R	\|^C	' "$T/st19/seen.tsv" &&
  pass "19. DRY_RUN=0: no alert note for any of the eight; the two pending ones stay out of the ledger" ||
  fail "19. note (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"
: >"$SP/registry.tsv"
run DONE_CLAIM_REPO_DIRS="$T/rr" DONE_CLAIM_STATE_DIR="$T/st19"; rc=$?
v="$(for k in R C; do printf '%s=%s ' "$k" "$(verdict $k)"; done)"
[ "$rc" = 0 ] && [ "$v" = "R=would-alert C=would-alert " ] &&
  pass "19. the author retired, the reviewers' review-branch shas alert again (the -<topic> match needs a live lane)" ||
  fail "19. author retired (rc $rc) got '$v': $(cat "$T/o")"

# 20. SPL-3673 (alarms 166d17f7, c4933166, bb60fd55 on SPL-3481: c-271's
# 9286598f6, a80eb4de5, 8cf3fef52 sit on origin/review/grok-dispatch-grade,
# synthetic here): a sha on origin/review/* of a retired lane is "on review
# branch <name>, not on master", and a result that says it is not landed
# raises no alarm (verdict review, ledger). A result claiming the same sha
# landed alerts with that wording; a sha on no branch still alerts as today.
SP="$T/spool20"
mkdir -p "$SP"
rg spl fetch -q origin
RVB=$(park "grok dispatch grade" review/grok-dispatch-grade)
for i in $(seq 1 50); do
  NOB20=$(rg spl commit-tree -p origin/master -m "nowhere 20 $i" "origin/master^{tree}")
  [[ "${NOB20:0:9}" =~ [a-f] ]] && break
done
rg spl fetch -q origin
msg c-002/archive rvnot c-271 c-002 30 "SPL-3481 pushed ${RVB:0:9} on a review branch, not on master; waiting for R7"
msg c-002/archive rvsay c-272 c-002 30 "SPL-3481: ${RVB:0:9}, not landed yet (review/grok-dispatch-grade)"
msg c-002/archive rvland c-273 c-002 30 "SPL-3481 landed ${RVB:0:9}"
msg c-002/archive nowhere c-274 c-002 30 "SPL-3481 ${NOB20:0:9}, not on master"
[[ "$(rg spl branch -r --contains "$RVB" --format='%(refname:short)')" == origin/review/grok-dispatch-grade ]] &&
  ! rg spl merge-base --is-ancestor "$RVB" origin/master && [ -z "$(rg spl branch -r --contains "$NOB20")" ] &&
  pass "20. control: ${RVB:0:9} sits only on origin/review/grok-dispatch-grade, ${NOB20:0:9} on no branch" ||
  fail "20. control: fixture"
run DONE_CLAIM_STATE_DIR="$T/st20"; rc=$?
v="$(for k in rvnot rvsay rvland nowhere; do printf '%s=%s ' "$k" "$(verdict $k)"; done)"
[ "$rc" = 0 ] && [ "$v" = "rvnot=review rvsay=review rvland=would-alert nowhere=would-alert " ] &&
  [ "$(awk -F'\t' '$1 == "rvnot" { print $5 }' "$T/o")" = "on review branch origin/review/grok-dispatch-grade, not on master: ${RVB:0:9}" ] &&
  grep -q '^OK done-claim-check: .* 2 would alert, 2 on a review branch' "$T/o" &&
  pass "20. SPL-3673: a retired lane's review-branch sha with 'not on master' / 'not landed' is review (row: on review branch <name>, not on master); one claimed landed and one on no branch would alert" ||
  fail "20. review branch (rc $rc) got '$v': $(cat "$T/o")"
run DRY_RUN=0 DONE_CLAIM_TO=c-009 DONE_CLAIM_STATE_DIR="$T/st20"; rc=$?
[ "$rc" = 0 ] && [ "$(grep -c '^SEND' "$T/calls.log")" = 2 ] && ! grep -q 'c-271\|c-272' "$T/calls.log" &&
  grep -q "c-273 result rvland .*: sha ${RVB:0:9} on review branch origin/review/grok-dispatch-grade, not on master$" "$T/calls.log" &&
  grep -q "c-274 result nowhere .*: sha ${NOB20:0:9} not in the repository$" "$T/calls.log" &&
  [ "$(grep -c '	review	' "$T/st20/seen.tsv")" = 2 ] &&
  pass "20. DRY_RUN=0: no note for the two not-landed review-branch results (ledger: review); the landed claim's note says 'on review branch <name>, not on master', the no-branch sha 'not in the repository'" ||
  fail "20. note (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"

# 21. SPL-3758 (alerts 14:30Z-15:15Z 10-26 on a commit-only lane's results;
# a-292's patch-id 53f45945; c-761's sha of a clone no list names, 7abf9fb9; synthetic here).
# (a) a commit-only repo (`git config spool.landedOnAnyBranch true` in its own
# clone, here with a local trunk as well) whose sha sits only on a work
# branch is landed; without the marker it alerts. (b) a sha on no branch of
# that repo still alerts. (c) the measured request-id shapes (gr-cmd-<id>.zip
# then the bare id, "result for <id>", "results/<id>/", "result `<id>`",
# "gr id `<id>`"; in a body naming a gr-cmd-<id> request, any 12-hex token
# that is no object: "VERIFY <id>", "push requests (<id>, <id>)") and a token
# after "patch-id" are no shas (a no-object 12-hex in a body with no gr-cmd
# request still alerts: case 1's nokey). (d) control: a
# real unlanded csi-spl sha beside them still alerts. (e) a clone the body
# names by its path is read for that message, on origin's trunk and its local
# master (c-761's clone could not fetch); a sha off both, or the same sha with
# the clone unnamed, alerts.
SP="$T/spool21"
mkdir -p "$SP"
mkrepo co
rg co config spool.localTrunk master
rg co checkout -q -b work-1 && rg co commit -q --allow-empty -m "work branch only" && lettered co 12 "work branch only"
COSHA=$(rg co rev-parse HEAD)
rg co checkout -q master
for i in $(seq 1 50); do
  CONONE=$(rg co commit-tree -p master -m "on no branch $i" "master^{tree}")
  [[ "${CONONE:0:12}" =~ [a-f] ]] && break
done
rg co worktree add -q -b c-821-c001-wf "$T/wt/c-821" master 2>/dev/null
git init -q -b master "$T/gr"
rg gr commit -q --allow-empty -m "gr base" && lettered gr 12 "gr base"
GRSHA=$(rg gr rev-parse HEAD)
rg gr checkout -q -b side && rg gr commit -q --allow-empty -m "gr side" && lettered gr 12 "gr side"
GRSIDE=$(rg gr rev-parse HEAD)
rg gr checkout -q master
rg spl fetch -q origin
for i in $(seq 1 50); do
  UNP21=$(rg spl commit-tree -p origin/master -m "unpushed 21 $i" "origin/master^{tree}")
  [[ "${UNP21:0:12}" =~ [a-f] ]] && break
done
RQ1=5f8e51a6d27a RQ2=8a7d2223b77e RQ3=6bd27058e0f1 RQ4=a607d6c1e44b RQ5=238b14e4abfe RQ6=b8dd31077e4a PATCHID=830fd121349f0e1b6164212f6bae87d2821bb5b0
printf 'c-821\tclaude\t%%1\t%s\t-\n' "$T/wt/c-821" >"$SP/registry.tsv"
for l in c-822 c-823 c-824 c-825; do printf '%s\tclaude\t%%9\t%s\t-\n' "$l" "$T/wt/c-563" >>"$SP/registry.tsv"; done
msg c-002/archive co1 c-821 c-002 30 "- \`w.v3.7.50.work-1.zip\` moved to archived/.
- \`gr-cmd-${RQ1}.zip\` (the VERIFY) moved to archived/; I am watching \`results/${RQ1}/\`.
- VERIFY-OK at ${COSHA:0:12} -> push once"
msg c-002/archive co2 c-821 c-002 30 "No result for ${RQ1} yet. Push result \`${RQ2}\`, queued once as gr id \`${RQ2}\`; landed ${CONONE:0:12}"
msg c-002/archive rq c-822 c-002 30 "VERIFY ${RQ3} exit 0; retry queued as gr-cmd-${RQ5}.zip, archived holds 2 push requests (${RQ6}, ${RQ5}); master as in result ${RQ4}; landed ${LANDED:0:12}"
msg c-002/archive pid c-822 c-002 25 "landed ${LANDED:0:12}, the same patch as patch-id ${PATCHID}"
msg c-002/archive ctl c-823 c-002 30 "landed ${UNP21:0:12}; verify gr-cmd-${RQ3}, result ${RQ4}"
msg c-002/archive named c-824 c-002 30 "\`$T/gr\` was fast-forwarded.
- sha: ${GRSHA:0:12}"
msg c-002/archive nside c-824 c-002 25 "\`$T/gr/\` has it.
- sha: ${GRSIDE:0:12}"
msg c-002/archive unnamed c-825 c-002 30 "- sha: ${GRSHA:0:12}"
! rg co merge-base --is-ancestor "$COSHA" master && [ "$(rg co branch --contains "$COSHA" --format='%(refname:short)')" = work-1 ] &&
  [ -z "$(rg co branch -a --contains "$CONONE")" ] && ! rg spl cat-file -e "$RQ1^{object}" 2>/dev/null &&
  ! rg spl merge-base --is-ancestor "$UNP21" origin/master && [ -z "$(rg gr branch -r)" ] &&
  pass "21. control: ${COSHA:0:12} sits only on work branch work-1, ${CONONE:0:12} on no branch; the request ids are no objects; ${UNP21:0:12} is unpushed; the gr clone never fetched" ||
  fail "21. control: fixture"
k21="co1 co2 rq pid ctl named nside unnamed"
run DONE_CLAIM_STATE_DIR="$T/st21"; rc=$?
v="$(for k in $k21; do printf '%s=%s ' "$k" "$(verdict $k)"; done)"
[ "$rc" = 0 ] && [ "$v" = "co1=would-alert co2=would-alert rq=landed pid=landed ctl=would-alert named=landed nside=would-alert unnamed=would-alert " ] &&
  pass "21. no marker: the work-branch sha of the repo alerts (the 10-26 defect, kept as the control)" ||
  fail "21. no marker (rc $rc) got '$v': $(cat "$T/o")"
rg co config spool.landedOnAnyBranch true
run DONE_CLAIM_STATE_DIR="$T/st21"; rc=$?
v="$(for k in $k21; do printf '%s=%s ' "$k" "$(verdict $k)"; done)"
row() { awk -F'\t' -v k="$1" '$1 == k { print $4 }' "$T/o"; }
[ "$rc" = 0 ] && [ "$v" = "co1=landed co2=would-alert rq=landed pid=landed ctl=would-alert named=landed nside=would-alert unnamed=would-alert " ] &&
  [ "$(row co1)" = "${COSHA:0:12}" ] && [ "$(row co2)" = "${CONONE:0:12}" ] && [ "$(row rq)" = "${LANDED:0:12}" ] &&
  [ "$(row pid)" = "${LANDED:0:12}" ] && [ "$(row ctl)" = "${UNP21:0:12}" ] &&
  pass "21. SPL-3758: (a) with spool.landedOnAnyBranch a work-branch sha is landed; (b) a sha on no branch alerts; (c) the request ids and the patch-id are no shas; (d) an unpushed csi-spl sha alerts; (e) a sha on a named clone's local master is landed, off it or unnamed it alerts" ||
  fail "21. commit-only / request id / patch-id / named repo (rc $rc) got '$v': $(cat "$T/o")"
run DRY_RUN=0 DONE_CLAIM_TO=c-009 DONE_CLAIM_STATE_DIR="$T/st21"; rc=$?
[ "$rc" = 0 ] && [ "$(grep -c '^SEND' "$T/calls.log")" = 4 ] &&
  grep -q "c-821 result co2 .*: sha ${CONONE:0:12} not in the repository$" "$T/calls.log" &&
  grep -q "c-823 result ctl .*: sha ${UNP21:0:12} not in the repository$" "$T/calls.log" &&
  ! grep -qE "c-822|result co1 |result named " "$T/calls.log" &&
  pass "21. DRY_RUN=0: four notes (no-branch sha, unpushed sha, off-trunk and unnamed gr shas), none for the work-branch, request-id, patch-id or named-clone results" ||
  fail "21. note (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"


# 22. SPL-4085 (alert 9c8aa4c2 on another box, n=1; synthetic here): a lane
# whose own worktree is a csi-spl one commits on a work branch of a box-local
# clone that sets spool.landedOnAnyBranch and spool.localTrunk. No list names
# it and the body names no path, so the check never read it and alerted. The
# box-local file $SPOOL_ROOT/done-claim-local-repos.txt lists it: its work
# branch sha is landed, a sha on no branch still alerts, a listed clone with
# neither marker is skipped with a WARN, and the clone is never fetched.
SP="$T/spool22"
mkdir -p "$SP"
git init -q -b master "$T/lc"
rg lc remote add origin "$T/no-such-origin.git"
rg lc commit -q --allow-empty -m "lc base"
rg lc config spool.localTrunk master && rg lc config spool.landedOnAnyBranch true
rg lc checkout -q -b work-22 && rg lc commit -q --allow-empty -m "work 22" && lettered lc 12 "work 22"
LCSHA=$(rg lc rev-parse HEAD)
rg lc checkout -q master
for i in $(seq 1 50); do
  LCNONE=$(rg lc commit-tree -p master -m "lc no branch $i" "master^{tree}")
  [[ "${LCNONE:0:12}" =~ [a-f] ]] && break
done
git init -q -b master "$T/plain"
rg plain commit -q --allow-empty -m "plain base"
rg plain checkout -q -b work-p && rg plain commit -q --allow-empty -m "plain work" && lettered plain 12 "plain work"
PLSHA=$(rg plain rev-parse HEAD)
: >"$SP/registry.tsv"
for l in c-901 c-902 c-903; do printf '%s\tclaude\t%%9\t%s\t-\n' "$l" "$T/wt/c-563" >>"$SP/registry.tsv"; done
msg c-002/archive lw c-901 c-002 30 "Committed on the work branch, no push (my brief).
- sha: ${LCSHA:0:12}"
msg c-002/archive ln c-902 c-002 30 "- sha: ${LCNONE:0:12}"
msg c-002/archive lp c-903 c-002 30 "- sha: ${PLSHA:0:12}"
url22="$(rg lc config --get remote.origin.url)"
[ "$(rg lc for-each-ref --contains "$LCSHA" --format='%(refname:short)' refs/heads)" = work-22 ] &&
  [ -z "$(rg lc branch -a --contains "$LCNONE")" ] && ! rg spl cat-file -e "$LCSHA^{object}" 2>/dev/null &&
  pass "22. control: ${LCSHA:0:12} sits only on work branch work-22 of the clone, ${LCNONE:0:12} on no branch; the lane's own repo lacks both" ||
  fail "22. control: fixture"
k22="lw ln lp"
run DONE_CLAIM_STATE_DIR="$T/st22"; rc=$?
v="$(for k in $k22; do printf '%s=%s ' "$k" "$(verdict $k)"; done)"
[ "$rc" = 0 ] && [ "$v" = "lw=would-alert ln=would-alert lp=would-alert " ] &&
  pass "22. RED CONTROL: the clone listed nowhere, its work-branch sha alerts (the 9c8aa4c2 shape)" ||
  fail "22. unlisted (rc $rc) got '$v': $(cat "$T/o")"
printf '# box-local: clones read unfetched\n%s\n%s  # no marker\n%s\nrelative/path\n' "$T/lc" "$T/plain" "$T/nope22" >"$SP/done-claim-local-repos.txt"
run DONE_CLAIM_STATE_DIR="$T/st22"; rc=$?
v="$(for k in $k22; do printf '%s=%s ' "$k" "$(verdict $k)"; done)"
[ "$rc" = 0 ] && [ "$v" = "lw=landed ln=would-alert lp=unchecked " ] &&
  grep -q "^lp	c-903	unchecked	${PLSHA:0:12}	not checked ($T/lc cannot be fetched here): ${PLSHA:0:12}$" "$T/o" &&
  grep -q "WARN .* lists $T/plain, which sets neither spool.landedOnAnyBranch nor spool.localTrunk: skipped" "$T/o" &&
  grep -q "WARN .* lists $T/nope22, no git clone: skipped" "$T/o" &&
  [ ! -e "$T/lc/.git/FETCH_HEAD" ] && [ "$(rg lc config --get remote.origin.url)" = "$url22" ] &&
  pass "22. SPL-4085: listed in the box-local file, the clone's work-branch sha is landed; a sha on no branch alerts; a sha in no repo read is not checked while the listed clone is read unfetched (SPL-7009); a listed clone with no marker and a missing path are skipped with a WARN; the clone is never fetched, its remote untouched" ||
  fail "22. listed (rc $rc) got '$v': $(cat "$T/o")"
run DONE_CLAIM_STATE_DIR="$T/st22" DONE_CLAIM_LOCAL_REPOS="$T/no-list"; rc=$?
[ "$rc" = 0 ] && [ "$(verdict lw)" = would-alert ] &&
  pass "22. DONE_CLAIM_LOCAL_REPOS names the list; a missing list lists none" ||
  fail "22. DONE_CLAIM_LOCAL_REPOS (rc $rc): $(cat "$T/o")"

# 22b. SPL-10019 (note 35ee62d4, n=1; synthetic here): the list names a clone
# through a link, to keep its real path out of the notes, and the check printed
# the path the link resolves to. Every output holds the path as listed.
N="$T/neutral22"
mkdir -p "$N" "$T/lc/sub"
ln -s "$T/lc" "$N/one" && ln -s "$T/plain" "$N/two"
listed22() { # <list line>...: the function's rows and WARNs
  printf '%s\n' "$@" >"$T/list22"; : >"$T/none22"
  SNIPPET='spl_done_claim_listed "$L22" "$R22"' in_orc L22="$T/list22" R22="$T/none22" 2>&1
}
real22() { grep -qE "$T/(lc|plain)" "$@"; }
got="$(listed22 "$N/one"; listed22 "$N/one work-22"; listed22 "$N/one/sub"; listed22 "$N/one" "$T/lc"; listed22 "$N/one nope22"; listed22 "$N/two")"
rg plain config spool.landedOnAnyBranch true
got+=$'\n'"$(listed22 "$N/two")"
rg plain config --unset spool.landedOnAnyBranch
want="$N/one refs/heads/master
$N/one work-22
$N/one/sub refs/heads/master
$N/one refs/heads/master
WARN $T/list22 names nope22 for $N/one, no commit: skipped
WARN $T/list22 lists $N/two, which sets neither spool.landedOnAnyBranch nor spool.localTrunk: skipped
$N/two refs/heads/master"
[ "$got" = "$want" ] &&
  pass "22b. SPL-10019: a clone listed through a link, or by a folder below its top, is printed as listed, in the rows and the WARNs; link and real path listed together are one row" ||
  fail "22b. function output: $got"
printf '%s\n' "$N/one" "$T/lc" "$N/two" >"$SP/done-claim-local-repos.txt"
sed 's/^printf .*/cat "$f" >>"$STUB_LOG"/' "$T/send.sh" >"$T/send22.sh"
run DRY_RUN=0 DONE_CLAIM_TO=c-009 DONE_CLAIM_STATE_DIR="$T/st22b" DONE_CLAIM_SEND="$T/send22.sh"; rc=$?
v="$(for k in $k22; do printf '%s=%s ' "$k" "$(verdict $k)"; done)"
[ "$rc" = 0 ] && [ "$v" = "lw=landed ln=alert lp=unchecked " ] &&
  [ "$(grep -cE "^- checked .*, $N/one refs/heads/master$" "$T/calls.log")" = 1 ] &&
  grep -q "not checked ($N/one cannot be fetched here)" "$T/o" && grep -q "WARN .* lists $N/two, which" "$T/o" &&
  ! real22 "$T/o" "$T/calls.log" "$T/st22b/seen.tsv" &&
  pass "22b. the note, the result rows, the WARN and the ledger hold the link's path, never the clone's; the clone's shas are judged as in 22" ||
  fail "22b. note (rc $rc) got '$v': $(cat "$T/o") // $(cat "$T/calls.log")"

# 23. SPL-4085 (c-002 msg 60b5dc28, n=3 on 10-28: c-441's 9cf514e0, c-522's
# f96219df, c-533's fdbbffeb; synthetic here): a patch-id in a table column
# headed "patch-id", after "patch-ids", or after "patch-id (`git show ...`):"
# is no sha, so a live lane's review request on its origin/review/<id>-...
# branch is pending (SPL-3116), a pre-amend sha with the same stable patch-id
# included. Controls: a done claim with a sha on no branch alerts, patch-id
# beside it or not; a review request with a sha of another patch on no branch
# alerts. SPL-7639 round 3: a request that also names a landed trunk sha
# (c-923's "Landed, not live yet") stays pending: its review head is another
# change (another subject), no pre-rebase head of that trunk sha.
SP="$T/spool23"
mkdir -p "$SP"
rg spl fetch -q origin
rg spl checkout -q -b c-923-fix origin/master
echo r23 >"$T/spl/f23" && rg spl add f23 && rg spl commit -q -m "rv23" && lettered spl 9 "rv23"
OLD23=$(rg spl rev-parse HEAD)
rg spl commit -q --amend -m "rv23, message changed" && lettered spl 9 "rv23, message changed"
RV23=$(rg spl rev-parse HEAD)
rg spl push -q origin HEAD:refs/heads/review/c-923-fix
rg spl checkout -q --detach origin/master
echo n23 >"$T/spl/g23" && rg spl add g23 && rg spl commit -q -m "nb23" && lettered spl 9 "nb23"
NB23=$(rg spl rev-parse HEAD)
rg spl checkout -q master
rg spl fetch -q origin
PID23=$(rg spl show "$RV23" | git patch-id --stable | cut -d' ' -f1)
printf 'c-923\tclaude\t%%9\t%s\t-\n' "$T/wt/c-563" >"$SP/registry.tsv"
printf '# path\tkind\tagent\tbox\tbranch\tfinished_at\n' >"$SP/workdirs.tsv"
for l in c-921 c-924; do
  printf '%s\tworktree\t%s\tbox-a\t%s-c002-fix\t%s\n' "$T/wt/c-563" "$l" "$l" "$(iso "$NOW")" >>"$SP/workdirs.tsv"
done
msg c-002/archive pidtab c-921 c-002 30 "**Live on dev and prd.**

| commit | sha on master | patch-id |
|---|---|---|
| orc action | \`${LANDED:0:9}\` | bc963e89c54f (= reviewed) |
| docs | \`${LANDED:0:9}\` | — |"
msg c-002/archive pids c-923 c-002 30 "**Landed, not live yet**
- \`${LANDED:0:9}\` (patch-ids \`1d12336ba982\` and \`b505af53bd8f\`, the pair you approved).
**For R7 review: branch \`review/c-923-fix\` = \`${RV23:0:9}\`**
1. \`${RV23:0:9}\` (patch-id \`3a5113c89ec9\`): the fix.
Ask: an R7 reviewer for \`${RV23:0:9}\`, then your go."
msg c-002/archive r7 c-923 c-002 30 "**R7 review request**
- Review sha: \`${RV23}\` on \`review/c-923-fix\`
- patch-id (\`git show ${RV23:0:8} | git patch-id --stable\`): \`${PID23}\`
- \`do_check_pre_push\` on ${OLD23:0:9} (same patch-id; only the message changed since)"
msg c-002/archive ctl1 c-924 c-002 30 "landed \`${NB23:0:9}\` (patch-id \`9e9e9e9e9e9e\`)"
msg c-002/archive ctl2 c-923 c-002 30 "R7 review request: \`${RV23:0:9}\` and \`${NB23:0:9}\`"
[ -z "$(rg spl branch -a --contains "$OLD23")" ] && [ -z "$(rg spl branch -a --contains "$NB23")" ] &&
  [[ "$(rg spl branch -r --contains "$RV23" --format='%(refname:short)')" == origin/review/c-923-fix ]] &&
  [ "$(rg spl show "$OLD23" | git patch-id --stable | cut -d' ' -f1)" = "$PID23" ] && ! rg spl cat-file -e "$PID23^{object}" 2>/dev/null &&
  pass "23. control: ${RV23:0:9} sits only on origin/review/c-923-fix; ${OLD23:0:9} (same patch) and ${NB23:0:9} (another) on no branch; the patch-id is no object" ||
  fail "23. control: fixture"
k23="pidtab pids r7 ctl1 ctl2"
run DONE_CLAIM_STATE_DIR="$T/st23"; rc=$?
v="$(for k in $k23; do printf '%s=%s ' "$k" "$(verdict $k)"; done)"
[ "$rc" = 0 ] && [ "$v" = "pidtab=landed pids=pending r7=pending ctl1=would-alert ctl2=would-alert " ] &&
  [ "$(row pidtab)" = "${LANDED:0:9}" ] && [ "$(row ctl1)" = "${NB23:0:9}" ] &&
  [ "$(row r7)" = "$RV23 ${OLD23:0:9}" ] &&
  [ "$(row pids)" = "${LANDED:0:9} ${RV23:0:9}" ] &&
  pass "23. SPL-4085: patch-ids in a patch-id column, after 'patch-ids' and after 'patch-id (...):' are no shas; a live lane's review request on its review branch is pending, a same-patch pre-amend sha with it; one that also names a trunk sha of another change stays pending (SPL-7639 r3); a done claim with a sha on no branch and a review request with another patch on no branch alert" ||
  fail "23. patch-id / review request (rc $rc) got '$v': $(cat "$T/o")"
: >"$SP/registry.tsv"
msg c-002/archive r7nl c-923 c-002 30 "${RV23:0:9} and ${OLD23:0:9} (same patch-id), not landed yet"
run DONE_CLAIM_STATE_DIR="$T/st23"; rc=$?
[ "$rc" = 0 ] && [ "$(verdict r7)" = would-alert ] && [ "$(verdict r7nl)" = review ] &&
  grep -q "^r7nl	.*on review branch origin/review/c-923-fix (same patch as ${RV23:0:9}), not on master: ${OLD23:0:9}" "$T/o" &&
  pass "23. the lane retired: its review request alerts again (SPL-3116); one that says it is not landed is review, the same-patch sha 'on review branch <name> (same patch as <sha>)'" ||
  fail "23. retired (rc $rc): $(cat "$T/o")"

# 24. SPL-4836 (c-001 msg 3cfe4047, n=1 on another box; synthetic here): a
# listed clone is a live checkout whose local master lags until a redeploy,
# while a lane's sha lands on its origin/master. A list line "<path> <ref>"
# judges the clone on <ref>, spool.localTrunk or not; a bad ref is a WARN and
# the clone is skipped; a one-column line stays on its local trunk. The clone
# is never written: a commit pushed after its last fetch stays unknown to it.
SP="$T/spool24"
mkdir -p "$SP"
mkrepo lv
git clone -q "$T/lv.git" "$T/lv-push" 2>/dev/null
rg lv-push commit -q --allow-empty -m "on origin only" && lettered lv-push 12 "on origin only" && rg lv-push push -q origin HEAD:master
ORIG24=$(rg lv-push rev-parse HEAD)
rg lv fetch -q origin
rg lv checkout -q -b side24 && echo off >"$T/lv/off24" && rg lv add off24 && rg lv commit -q -m "off every trunk" && lettered lv 12 "off every trunk"
OFF24=$(rg lv rev-parse HEAD)
rg lv checkout -q master
git -C "$T/lv" config spool.localTrunk master
rg lv-push commit -q --allow-empty -m "after the last fetch" && rg lv-push push -q origin HEAD:master
NEW24=$(rg lv-push rev-parse HEAD)
REFS24=$(rg lv for-each-ref)
mkrepo bd
rg bd commit -q --allow-empty -m "local trunk, bad ref" && lettered bd 12 "local trunk, bad ref"
BD24=$(rg bd rev-parse HEAD)
git -C "$T/bd" config spool.localTrunk master
printf 'c-931\tclaude\t%%9\t%s\t-\nc-932\tclaude\t%%9\t%s\t-\nc-933\tclaude\t%%9\t%s\t-\n' "$T/wt/c-563" "$T/wt/c-563" "$T/wt/c-563" >"$SP/registry.tsv"
msg c-002/archive orig24 c-931 c-002 30 "- sha: ${ORIG24:0:12}"
msg c-002/archive off24 c-932 c-002 30 "- sha: ${OFF24:0:12}"
msg c-002/archive bad24 c-933 c-002 30 "- sha: ${BD24:0:12}"
! rg lv merge-base --is-ancestor "$ORIG24" master && rg lv merge-base --is-ancestor "$ORIG24" refs/remotes/origin/master &&
  ! rg lv cat-file -e "$NEW24^{object}" 2>/dev/null &&
  pass "24. control: ${ORIG24:0:12} is on the live clone's origin/master, not on its local master; ${NEW24:0:12} is not in the clone yet" ||
  fail "24. control: fixture"
printf '# box-local\n%s  # one column\n%s\n' "$T/lv" "$T/bd" >"$SP/done-claim-local-repos.txt"
run DONE_CLAIM_STATE_DIR="$T/st24"; rc=$?
v="$(for k in orig24 off24 bad24; do printf '%s=%s ' "$k" "$(verdict $k)"; done)"
[ "$rc" = 0 ] && [ "$v" = "orig24=would-alert off24=would-alert bad24=landed " ] &&
  pass "24. a one-column line keeps today's rule: spool.localTrunk judges on the local branch" ||
  fail "24. one column (rc $rc) got '$v': $(cat "$T/o")"
printf '# box-local\n%s origin/master  # the live checkout\n%s refs/heads/nope24\n' "$T/lv" "$T/bd" >"$SP/done-claim-local-repos.txt"
run DONE_CLAIM_STATE_DIR="$T/st24"; rc=$?
v="$(for k in orig24 off24 bad24; do printf '%s=%s ' "$k" "$(verdict $k)"; done)"
[ "$rc" = 0 ] && [ "$v" = "orig24=landed off24=would-alert bad24=unchecked " ] &&
  grep -q "^bad24	c-933	unchecked	${BD24:0:12}	not checked ($T/lv cannot be fetched here): ${BD24:0:12}$" "$T/o" &&
  grep -q "WARN .*refs/heads/nope24.*skipped" "$T/o" && ! grep -q FATAL "$T/o" &&
  pass "24. SPL-4836: a sha on the ref a list line names is landed though the clone's localTrunk lags; a sha off that ref alerts; a bad ref is a WARN and the clone is skipped, never a FATAL; its sha, in no repo read, is not checked while the other listed clone is read unfetched (SPL-7009)" ||
  fail "24. listed ref (rc $rc) got '$v': $(cat "$T/o")"
[ "$(rg lv for-each-ref)" = "$REFS24" ] && ! rg lv cat-file -e "$NEW24^{object}" 2>/dev/null &&
  pass "24. the listed clone is read unfetched: its refs are unchanged and the commit pushed after its last fetch is still unknown to it" ||
  fail "24. the listed clone was written: $(rg lv for-each-ref)"

# 25. SPL-5248 (c-001 notes db70d60e, 2207c5fb, 11-10, n=1: c-865's
# cd0d7dfc9, on a box-side GitHub-only repo's trunk, alerted "not an object in any
# repository"; synthetic here): the box's clone of a GitHub-only repo (a row
# of the box-side landed-repos file) is listed in done-claim-local-repos.txt
# but never fetched, so its origin/master lacks the landed sha. The sha is
# read on GitHub (a stubbed gh): on its trunk it is landed; an unknown sha
# still alerts; gh failing is not checked, never an alert; and no git command
# runs in that clone (a PATH-stubbed git logs every call in it).
SP="$T/spool25"
mkdir -p "$SP"
mkrepo far-rel
git clone -q "$T/far-rel.git" "$T/far-push" 2>/dev/null
rg far-push commit -q --allow-empty -m "far landed" && lettered far-push 12 "far landed" && rg far-push push -q origin HEAD:master
FAR25=$(rg far-push rev-parse HEAD)
printf 'env:\n  box:\n    landed_repos:\n      - {name: far-rel, github: example-org/far-rel, trunk: master, box: box-a}\n' >"$T/landed25.yaml"
chmod 644 "$T/landed25.yaml"
printf '%s origin/master\n' "$T/far-rel" >"$SP/done-claim-local-repos.txt"
rg far-rel worktree add -q -b c-944-c002-far "$T/wt25/c-944" origin/master 2>/dev/null
printf 'c-941\tclaude\t%%9\t%s\t-\nc-942\tclaude\t%%9\t%s\t-\nc-943\tclaude\t%%9\t%s\t-\nc-944\tclaude\t%%9\t%s\t-\n' \
  "$T/wt/c-563" "$T/wt/c-563" "$T/wt/c-563" "$T/wt25/c-944" >"$SP/registry.tsv"
msg c-002/archive gh25 c-941 c-002 30 "- sha: ${FAR25:0:12}"
msg c-002/archive unk25 c-942 c-002 30 "- sha: feedface0129"
msg c-002/archive body25 c-943 c-002 30 "landed in $T/far-rel: ${FAR25:0:12}"
msg c-002/archive own25 c-944 c-002 30 "- sha: ${FAR25:0:12}"
cat >"$T/stub/gh" <<'EOF'
#!/bin/bash
echo "gh $*" >>"$GH25_LOG"
[ "${GH25_DOWN:-0}" = 1 ] && exit 1
case "$2" in
  repos/example-org/far-rel) echo example-org/far-rel ;;
  repos/example-org/far-rel/branches/master) echo master ;;
  repos/example-org/far-rel/commits/*) s="${2##*/}"; [ "${GH25_FULL#"$s"}" != "$GH25_FULL" ] || exit 1; echo "$GH25_FULL" ;;
  repos/example-org/far-rel/compare/master...*) echo behind ;;
  *) exit 1 ;;
esac
EOF
mkdir -p "$T/gitstub"
cat >"$T/gitstub/git" <<'EOF'
#!/bin/bash
d="$PWD"
for ((i = 1; i < $#; i++)); do [ "${!i}" = -C ] && { i=$((i + 1)); d="${!i}"; }; done
case "$d" in "$GIT25_WATCH" | "$GIT25_WATCH"/*) echo "git $d $*" >>"$GIT25_LOG" ;; esac
exec "$GIT25_REAL" "$@"
EOF
chmod +x "$T/stub/gh" "$T/gitstub/git"
! rg far-rel cat-file -e "$FAR25^{object}" 2>/dev/null &&
  pass "25. control: the never-fetched clone lacks ${FAR25:0:12}, which is on its origin's master" || fail "25. control: fixture"
run25() {
  : >"$T/gh25.log"; : >"$T/git25.log"
  run DONE_CLAIM_STATE_DIR="$T/st25" SPOOL_LANDED_REPOS_FILE="$T/landed25.yaml" GH25_LOG="$T/gh25.log" GH25_FULL="$FAR25" \
    GIT25_WATCH="$T/far-rel" GIT25_LOG="$T/git25.log" GIT25_REAL="$(command -v git)" PATH="$T/gitstub:$T/stub:$PATH" "$@"
}
run25; rc=$?
v="$(for k in gh25 unk25 body25 own25; do printf '%s=%s ' "$k" "$(verdict $k)"; done)"
[ "$rc" = 0 ] && [ "$v" = "gh25=landed unk25=would-alert body25=landed own25=landed " ] &&
  grep -q "compare/master...$FAR25" "$T/gh25.log" &&
  pass "25. a sha on the GitHub trunk of a GitHub-only repo (gh compare 'behind') is landed, also with the clone's path in the body or from a lane working in a worktree of that clone; an unknown sha (gh: no such commit) still alerts" ||
  fail "25. on GitHub (rc $rc) got '$v': $(cat "$T/o") // gh: $(cat "$T/gh25.log")"
[ "$rc" = 0 ] && [ ! -s "$T/git25.log" ] &&
  grep -q "WARN .* lists $T/far-rel, the clone of a GitHub-only landed repo: never read here" "$T/o" &&
  pass "25. no git command runs in the listed (body-named, a lane's own) clone of the GitHub-only repo: 0 calls there" ||
  fail "25. git ran in the clone ($(wc -l <"$T/git25.log") calls): $(head -5 "$T/git25.log")"
run25 GH25_DOWN=1; rc=$?
v="$(for k in gh25 unk25 body25 own25; do printf '%s=%s ' "$k" "$(verdict $k)"; done)"
[ "$rc" = 0 ] && [ "$v" = "gh25=unchecked unk25=unchecked body25=unchecked own25=unchecked " ] && [ ! -s "$T/git25.log" ] &&
  grep -q "^gh25	.*not checked (a workspace repo on GitHub not read (gh failed)): ${FAR25:0:12}" "$T/o" &&
  [ -z "$(grep -v WARN "$T/o" | grep example-org)" ] &&
  pass "25. gh failing: every sha known nowhere is not checked, never an alert, the reason in the row; a box-side row is named 'a workspace repo', never by name" ||
  fail "25. gh down (rc $rc) got '$v': $(cat "$T/o")"
rm -f "$T/stub/gh"

# 26. SPL-5724 (c-001 checks 9cdfc92e, 5f28a9ab, 11-16, n=2 of one lane:
# c-717's results 7bbd40b6 and de8b6dec claimed a qto doc, "No git commit
# (spec 113: the DB is the source)", and read "no sha not in the
# repository"; their shapes here): a result with no sha that names its doc
# by a label (`doc id <uuid>`, `qto doc <8 hex>`, a `doc:` line) is verdict
# doc: ledger, no note. With no such label, or with a sha off trunk, it
# alerts as before; a doc label never hides a sha claim.
SP="$T/spool26"
mkdir -p "$SP"
DOCID=341eab79-a703-43d3-8c81-f9b64858bd07
msg c-002/archive doc1 c-717 c-002 30 "c-717 (SPL-9101) DONE, verified: the csitea Qto doc **\"Billing: how it works\"**, doc id \`$DOCID\`, workspace csitea, prd.
No git commit (spec 113: the DB is the source)."
msg c-002/archive doc2 c-717 c-002 30 "csitea Qto doc ${DOCID:0:8} billing how-to written (1, 1.1-1.5); SPL-9101 done, no commit
sha: none
detail: /var/spool-hub/reports/c-717.md"
msg c-002/archive doc3 c-718 c-002 30 "- doc: $DOCID
written, no commit"
msg c-002/archive doctxt c-719 c-002 30 "the doc is written in the doc store, no commit (spec 113)"
msg c-002/archive docsha c-720 c-002 30 "doc id $DOCID written; landed ${NOB20:0:9}"
run DONE_CLAIM_STATE_DIR="$T/st26"; rc=$?
v="$(for k in doc1 doc2 doc3 doctxt docsha; do printf '%s=%s ' "$k" "$(verdict $k)"; done)"
[ "$rc" = 0 ] && [ "$v" = "doc1=doc doc2=doc doc3=doc doctxt=would-alert docsha=would-alert " ] &&
  grep -q '^doc1	c-717	doc	no-sha$' "$T/o" && grep -q '^OK done-claim-check: .* 2 would alert, .*, 3 doc-store' "$T/o" &&
  pass "26. SPL-5724: a no-sha result naming its doc by a label (doc id <uuid>, Qto doc <8 hex>, a doc: line) is doc; prose without a label, and a doc id beside an unpushed sha, would alert" ||
  fail "26. doc store (rc $rc) got '$v': $(cat "$T/o")"
run DRY_RUN=0 DONE_CLAIM_TO=c-009 DONE_CLAIM_STATE_DIR="$T/st26"; rc=$?
[ "$rc" = 0 ] && [ "$(grep -c '^SEND' "$T/calls.log")" = 2 ] && ! grep -q 'c-717\|c-718' "$T/calls.log" &&
  grep -q "c-719 result doctxt .*: names no sha (a commit sha is 9-12 or 40 hex digits, 8-digit forms are not read)$" "$T/calls.log" &&
  [ "$(grep -c '	doc	' "$T/st26/seen.tsv")" = 3 ] &&
  pass "26. DRY_RUN=0: no note for the three doc-store results (ledger: doc); the unlabelled no-sha result and the doc id beside an unpushed sha each get their note" ||
  fail "26. note (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"

# 27. SPL-5841 (c-001 notes ae882c5d + 32ba635a, 11-17, n=1): c-369's result
# named its landed shas in 8-hex form only, beside 11-digit CI run ids; the
# note read "no sha not in the repository" and a reader took it for a missing
# land. Same verdict (8 hex is no sha), new text: "names no sha", with the
# forms that count; a run id is never reported as a sha.
SP="$T/spool27"
mkdir -p "$SP"
msg c-002/archive c369 c-369 c-002 30 "SPL-9141 landed and deployed: ${LANDED:0:8}, ${REVIEW:0:8}, ${OTHER:0:8}
CI runs 19412345678 19412345679 green, deploy run 19412345680"
run DRY_RUN=0 DONE_CLAIM_TO=c-009 DONE_CLAIM_STATE_DIR="$T/st27"; rc=$?
[ "$rc" = 0 ] && [ "$(verdict c369)" = alert ] && grep -q '^c369	.*no-sha$' "$T/o" &&
  grep -q "^SEND c-009 done-claim-check done-claim check: c-369 result c369 (.*): names no sha (a commit sha is 9-12 or 40 hex digits, 8-digit forms are not read)$" "$T/calls.log" &&
  ! grep -q "1941234567\|not in the repository" "$T/calls.log" &&
  pass "27. SPL-5841: a result naming its shas in 8 hex beside 11-digit run ids still alerts, and the note says it names no sha (9-12 or 40 hex count, 8 hex is not read), never 'not in the repository' nor a run id as a sha" ||
  fail "27. no-sha wording (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"

# 28. SPL-6460 (c-001 alert 0d040018 on c-114's result bdceddbd, 11-25, n=1;
# synthetic names here): a sha on a review/* head of a GitHub-only landed
# repo, read on GitHub off its trunk (compare "ahead"), alerted "not an object
# in any repository": the note judged it on the local clones only. Now the
# note names the repo (a box-side row: "a workspace repo", SPL-5083) and the
# review head; a sha on the trunk stays landed, a sha in no repo still reads
# "not an object". gh is stubbed: no network, no clone.
SP="$T/spool28"
mkdir -p "$SP" "$T/stub"
printf 'env:\n  box:\n    landed_repos:\n      - {name: far-rel28, github: example-org/far-rel28, trunk: master}\n' >"$T/cnf28.yaml"
printf 'env:\n  box:\n    landed_repos:\n      - {name: far-rel28, github: example-org/far-rel28, trunk: master, box: box-a}\n' >"$T/box28.yaml"
chmod 644 "$T/box28.yaml"
TRK28=abcdef0123456789abcdef0123456789abcdef01
REV28=bcdef0123456789abcdef0123456789abcdef012
printf 'c-951\tclaude\t%%9\t%s\t-\nc-952\tclaude\t%%9\t%s\t-\nc-953\tclaude\t%%9\t%s\t-\n' \
  "$T/wt/c-563" "$T/wt/c-563" "$T/wt/c-563" >"$SP/registry.tsv"
msg c-002/archive trk28 c-951 c-002 30 "- sha: ${TRK28:0:12}"
msg c-002/archive rev28 c-952 c-002 30 "- sha: ${REV28:0:12}"
msg c-002/archive unk28 c-953 c-002 30 "- sha: feedface0130"
cat >"$T/stub/gh" <<'EOF'
#!/bin/bash
echo "gh $*" >>"$GH28_LOG"
r=repos/example-org/far-rel28
case "$2" in
  "$r") echo example-org/far-rel28 ;;
  "$r"/branches/master) echo master ;;
  "$r"/commits/"$GH28_REV"/branches-where-head) printf 'c-952-wip\nreview/c-999-x\n' ;;
  "$r"/commits/*) s="${2##*/}"
    for f in "$GH28_TRK" "$GH28_REV"; do [ "${f#"$s"}" != "$f" ] && { echo "$f"; exit 0; }; done; exit 1 ;;
  "$r"/compare/master..."$GH28_TRK") echo behind ;;
  "$r"/compare/master..."$GH28_REV") echo ahead ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$T/stub/gh"
run28() {
  : >"$T/gh28.log"
  run GH28_LOG="$T/gh28.log" GH28_TRK="$TRK28" GH28_REV="$REV28" "$@"
}
N28="done-claim-check done-claim check: c-95[23] result"
run28 DONE_CLAIM_STATE_DIR="$T/st28" LANE_LANDED_CNF="$T/cnf28.yaml"; rc=$?
v="$(for k in trk28 rev28 unk28; do printf '%s=%s ' "$k" "$(verdict $k)"; done)"
[ "$rc" = 0 ] && [ "$v" = "trk28=landed rev28=would-alert unk28=would-alert " ] && grep -q "compare/master...$TRK28" "$T/gh28.log" &&
  pass "28. SPL-6460: a sha on the trunk of a GitHub-only row (gh compare 'behind') is landed; a sha only on a review head ('ahead') and a sha in no repo would alert" ||
  fail "28. GitHub-only row (rc $rc) got '$v': $(cat "$T/o") // gh: $(cat "$T/gh28.log")"
run28 DONE_CLAIM_STATE_DIR="$T/st28a" LANE_LANDED_CNF="$T/cnf28.yaml" DRY_RUN=0 DONE_CLAIM_TO=c-009; rc=$?
[ "$rc" = 0 ] && [ "$(verdict trk28)" = landed ] &&
  grep -q "^SEND c-009 $N28 rev28 (.*): sha ${REV28:0:12} in far-rel28 on GitHub (example-org/far-rel28), on review/c-999-x, not on master$" "$T/calls.log" &&
  grep -q "^SEND c-009 $N28 unk28 (.*): sha feedface0130 not an object in any repository (a pre-rebase sha?)$" "$T/calls.log" &&
  ! grep "rev28" "$T/calls.log" | grep "not an object" >/dev/null &&
  pass "28. SPL-6460: the note for a sha only on a review head of a cnf GitHub-only repo names that repo, the review branch and the trunk, never 'not an object in any repository'; a sha in no repo still reads 'not an object'" ||
  fail "28. cnf row note (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"
run28 DONE_CLAIM_STATE_DIR="$T/st28b" SPOOL_LANDED_REPOS_FILE="$T/box28.yaml" DRY_RUN=0 DONE_CLAIM_TO=c-009; rc=$?
[ "$rc" = 0 ] && [ "$(verdict trk28)" = landed ] &&
  grep -q "^SEND c-009 $N28 rev28 (.*): sha ${REV28:0:12} in a workspace repo on GitHub, on review/c-999-x, not on master$" "$T/calls.log" &&
  grep -q "^SEND c-009 $N28 unk28 (.*): sha feedface0130 not an object in any repository (a pre-rebase sha?)$" "$T/calls.log" &&
  ! grep -q "far-rel28" "$T/calls.log" &&
  pass "28. SPL-6460: a box-side GitHub-only row (a repo the tree must not name): the same note reads 'a workspace repo on GitHub', no repo name in it" ||
  fail "28. box-side row note (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"
rm -f "$T/stub/gh"

# 34. SPL-10019 (five notes of 12-29 printed a workspace clone's path in their
# "on:" line, n=5): a clone of the workspace box map is "a workspace repo" in
# the note's "on:" line, the rows and the WARNs, also as a lane's own repo whose
# fetch failed; a public clone keeps its path; a sha on the map clone's trunk
# is still landed.
SP="$T/spool34"
mkdir -p "$SP"
mkrepo ws34; mkrepo wsb34
rg ws34 commit -q --allow-empty -m "ws landed" && lettered ws34 12 "ws landed" && rg ws34 push -q origin HEAD:master
WS34=$(rg ws34 rev-parse HEAD)
rg wsb34 worktree add -q -b c-952-c002-x "$T/wt34/c-952" origin/master 2>/dev/null
rg wsb34 remote set-url origin "$T/no-such-origin.git"
row34() { printf 'ws-%s\tprd\tsite-%s\t%s\tmaster\thttps://%s.example.com\tc-90%s\tbox-a\n' "$1" "$1" "$2" "$1" "$3"; }
row34 a "$T/ws34" 1 >"$T/ws34-map.tsv"
{ row34 a "$T/ws34" 1; row34 b "$T/wsb34" 2; } >"$T/wsb34-map.tsv"
printf 'c-951\tclaude\t%%9\t%s\t-\nc-952\tclaude\t%%9\t%s\t-\n' "$T/wt/c-563" "$T/wt34/c-952" >"$SP/registry.tsv"
msg c-002/archive ws34 c-951 c-002 30 "- sha: ${WS34:0:12}"
msg c-002/archive unk34 c-951 c-002 30 "- sha: feedface0134"
run DONE_CLAIM_STATE_DIR="$T/st34" SPOOL_WORKSPACE_REPOS_MAP="$T/ws34-map.tsv" SPOOL_BOX_TAG=box-a; rc=$?
v="$(for k in ws34 unk34; do printf '%s=%s ' "$k" "$(verdict $k)"; done)"
[ "$rc" = 0 ] && [ "$v" = "ws34=landed unk34=would-alert " ] && ! grep -q "$T/ws34" "$T/o" &&
  pass "34. SPL-10019: a sha on a map clone's trunk is landed, an unknown sha still alerts; no output names the clone's path" ||
  fail "34. map clone (rc $rc) got '$v': $(cat "$T/o")"
printf '%s origin/master\n%s origin/master\n' "$T/ws34" "$T/spl" >"$T/repos34"
SNIPPET='spl_done_claim_note c-951 unk34 ts task feedface0134 "$R34"' in_orc SPOOL_TEST=1 R34="$T/repos34" \
  SPOOL_WORKSPACE_REPOS_MAP="$T/ws34-map.tsv" >"$T/o" 2>&1
grep -qx -- "- checked 15 min after the result, on: a workspace repo origin/master, $T/spl origin/master" "$T/o" &&
  ! grep -q "$T/ws34" "$T/o" &&
  pass "34. SPL-10019: the note's 'on:' line names a map clone 'a workspace repo', a public clone by its path" ||
  fail "34. note on: line: $(cat "$T/o")"
printf 'x\tc-952@box-a\n' >"$T/due34"; : >"$T/repos34b"; : >"$T/unchk34"
SNIPPET='spl_done_claim_lane_repos "$SP" "$T/due34" "$T/repos34b" "$T/unchk34" >"$T/stale34" && spl_done_claim_stale "$T/stale34" c-952@box-a' \
  in_orc SPOOL_TEST=1 SP="$SP" T="$T" SPOOL_WORKSPACE_REPOS_MAP="$T/wsb34-map.tsv" >"$T/o" 2>&1
[ "$(cat "$T/repos34b")" = "$T/wsb34 origin/master" ] &&
  grep -qx "own repo a workspace repo not fetched, judged on its last fetched origin/master" "$T/o" &&
  grep -q "WARN git fetch origin failed in a workspace repo (c-952's own repo)" "$T/o" &&
  grep -qx "R	$T/wsb34	git fetch failed in a workspace repo" "$T/unchk34" && ! grep -q "$T/wsb34" "$T/o" &&
  pass "34. SPL-10019: a lane's own repo that is a map clone: the repos file keeps its path, its WARN, R row and stale text read 'a workspace repo'" ||
  fail "34. lane own map clone: $(cat "$T/o") // $(cat "$T/repos34b") // $(cat "$T/unchk34")"
# Text only, no clone needed: the last line has no newline; a path holds a blank.
row34 c "$T/my repo34" 3 >"$T/blank34-map.tsv"
printf '%s origin/master' "$T/pub34" >"$T/on34a"
printf '%s origin/master\n%s origin/main' "$T/my repo34" "$T/pub34" >"$T/on34b"
printf 'c-953\t%s origin/master\n' "$T/my repo34" >"$T/stale34c"
txt34() { SNIPPET="$1" in_orc SPOOL_TEST=1 T="$T" SPOOL_WORKSPACE_REPOS_MAP="$T/blank34-map.tsv" 2>&1; }
v="$(txt34 'spl_done_claim_on "$T/on34a"')"
[ "$v" = "$T/pub34 origin/master" ] &&
  pass "34. SPL-10019: a last repos line without a newline is printed" || fail "34. no last newline: '$v'"
v="$(txt34 'spl_done_claim_on "$T/on34b"; echo; spl_done_claim_stale "$T/stale34c" c-953@box-a')"
[ "$v" = "a workspace repo origin/master, $T/pub34 origin/main
own repo a workspace repo not fetched, judged on its last fetched origin/master" ] &&
  pass "34. SPL-10019: a map clone at a path with a blank is 'a workspace repo' in the on: and the stale text" ||
  fail "34. path with a blank: '$v'"
v="$(txt34 'spl_done_claim_stale "$T/no-such-stale34" c-953; echo "rc=$?"')"
[ "$v" = "rc=0" ] && pass "34. SPL-10019: a missing stale file prints nothing, rc 0" || fail "34. missing stale file: '$v'"

# 29. SPL-6934 (c-752's results a3370ef8, 278dc427 and e1125d65 of 11-30, n=3,
# alerted "not an object in any repository"): a run-on-box command id
# written as "job <12 hex>" or as a bare old->new resend pair, with no
# gr-cmd- prefix, is no sha, and so is every other no-object 12-hex token of
# that body ("7 already confirmed (<id> ...)"). A pre-rebase sha beside a
# rebase's "<old>-><new>" (its new side a commit) or beside a "job <commit>"
# still alerts "not an object" (c-289's W1: a commit after "job" never arms
# the drop), a commit after "job" is still a sha, and "job" in prose ("did
# the job, <sha>") arms nothing (N2). SPL-7639 round 3: the body that marks
# "<old>-><trunk sha>" is landed, no note (the pre-rebase sha is still READ,
# the row's shas); "job <trunk sha>, old <sha>" marks nothing and still
# alerts (R7 r2 W1 a: a trunk sha beside an unlanded one clears nothing).
SP="$T/spool29"
mkdir -p "$SP"
for l in c-961 c-962 c-963 c-964 c-965 c-966; do printf '%s\tclaude\t%%9\t%s\t-\n' "$l" "$T/wt/c-563" >>"$SP/registry.tsv"; done
msg c-002/archive jobexit c-961 c-002 30 "c-961 update: check list + 103 SQL (zip) SENT 12:53:30Z (box job b6a112a6ae5d exit 0, read back), posted b589e1ff. No code change, no commit."
msg c-002/archive jobver c-962 c-002 30 "one UAT comment = 12529554, VERIFIED (job 8aa147cbd665), posted d6757d41. No code change, no commit."
msg c-002/archive resent c-963 c-002 30 "resent: a931cff2199e->66ff40af16d7, 82cfc506eab9->10e4f4d3b74f, 00290754ce31->112a832b0f9e (14:08Z); 7 already confirmed (c025e1367bbf afe8dba1d6ef dbf3dc01473e e0252b5192f9 340ffa948ba4 b6a112a6ae5d 8aa147cbd665)"
msg c-002/archive prerb c-964 c-002 30 "rebased feedface0141->${LANDED:0:12}, landed"
msg c-002/archive jobreal c-965 c-002 30 "VERIFIED (job ${LANDED:0:12}), old feedface0142"
msg c-002/archive jobprose c-966 c-002 30 "did the job, feedface0143 pushed"
k29="jobexit jobver resent prerb jobreal jobprose"
run DONE_CLAIM_STATE_DIR="$T/st29"; rc=$?
v="$(for k in $k29; do printf '%s=%s/%s ' "$k" "$(verdict $k)" "$(awk -F'\t' -v k="$k" '$1 == k { print $4 }' "$T/o")"; done)"
want="jobexit=would-alert/no-sha jobver=would-alert/no-sha resent=would-alert/no-sha prerb=landed/feedface0141 ${LANDED:0:12} jobreal=would-alert/${LANDED:0:12} feedface0142 jobprose=would-alert/feedface0143 "
[ "$rc" = 0 ] && [ "$v" = "$want" ] &&
  pass "29. SPL-6934: a run-on-box command id after 'job' or in a bare <id>-><id> resend list, and the body's other no-object 12-hex tokens, are no shas; a pre-rebase sha beside a rebase's <old>-><new> or a 'job <commit>' is still read (landed when marked '<old>-><trunk sha>', SPL-7639 r3), and so is a sha after 'job' in prose; a commit after 'job' is a landed sha" ||
  fail "29. run-on-box command ids (rc $rc) got '$v' want '$want': $(cat "$T/o")"
run DRY_RUN=0 DONE_CLAIM_TO=c-009 DONE_CLAIM_STATE_DIR="$T/st29a"; rc=$?
[ "$rc" = 0 ] && [ "$(grep -c '^SEND' "$T/calls.log")" = 5 ] &&
  [ "$(grep -c 'not an object' "$T/calls.log")" = 2 ] && ! grep -qE 'c-964 ' "$T/calls.log" &&
  grep -q "c-965 result jobreal .*: sha feedface0142 not an object in any repository (a pre-rebase sha?)$" "$T/calls.log" &&
  grep -q "c-966 result jobprose .*: sha feedface0143 not an object in any repository (a pre-rebase sha?)$" "$T/calls.log" &&
  ! grep -qE 'c-96[123] .*not an object|c-965 .*'"${LANDED:0:12}" "$T/calls.log" &&
  pass "29. DRY_RUN=0: no 'not an object' note for the three run-on-box bodies (each names no sha), none for a pre-rebase sha marked '<old>-><trunk sha>' (SPL-7639 r3), one for the sha beside 'job <trunk sha>' and one after 'job' in prose" ||
  fail "29. notes (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"


# 30. SPL-7009 (c-001 notes 4bfec276, 61e3fb77 on c-752's results, n=2 on
# 12-01; synthetic here): a listed clone (DONE_CLAIM_LOCAL_REPOS, read unfetched
# by design) lacks a sha the lane landed on its remote, a remote this box
# cannot fetch; the fetched repos lack it too. That sha is "not checked (<top>
# cannot be fetched here)", no note, no ledger; so is one beside a clone the
# body names. The control: every repo fetched, no list, no named clone, the
# same sha alerts "not an object in any repository" as before.
SP="$T/spool30"
mkdir -p "$SP"
mkrepo uc
git -C "$T/uc" config spool.localTrunk master
mkrepo nm
for l in c-971 c-972; do printf '%s\tclaude\t%%9\t%s\t-\n' "$l" "$T/wt/c-563" >>"$SP/registry.tsv"; done
msg c-002/archive uf30 c-971 c-002 30 "pushed on the remote: sha feedface0301"
msg c-002/archive nm30 c-972 c-002 30 "pushed from $T/nm: sha feedface0302"
ok30=1
for r in spl other uc nm; do rg "$r" cat-file -e "feedface0301^{object}" 2>/dev/null || rg "$r" cat-file -e "feedface0302^{object}" 2>/dev/null && ok30=0; done
[ "$ok30" = 1 ] && pass "30. control: neither sha is an object in any repo of the fixture" || fail "30. control: fixture"
run DONE_CLAIM_STATE_DIR="$T/st30"; rc=$?
v="$(for k in uf30 nm30; do printf '%s=%s ' "$k" "$(verdict $k)"; done)"
[ "$rc" = 0 ] && [ "$v" = "uf30=would-alert nm30=unchecked " ] &&
  grep -q "^nm30	c-972	unchecked	feedface0302	not checked ($T/nm cannot be fetched here): feedface0302$" "$T/o" &&
  pass "30. no list, every repo fetched, a sha in no repo alerts as before; a clone the body names is read unfetched, its absent sha is not checked" ||
  fail "30. control (rc $rc) got '$v': $(cat "$T/o")"
printf '%s\n' "$T/uc" >"$SP/done-claim-local-repos.txt"
run DONE_CLAIM_STATE_DIR="$T/st30"; rc=$?
v="$(for k in uf30 nm30; do printf '%s=%s ' "$k" "$(verdict $k)"; done)"
[ "$rc" = 0 ] && [ "$v" = "uf30=unchecked nm30=unchecked " ] &&
  grep -q "^uf30	c-971	unchecked	feedface0301	not checked ($T/uc cannot be fetched here): feedface0301$" "$T/o" &&
  pass "30. SPL-7009: a sha in no repo while a listed clone is read unfetched is not checked (<top> cannot be fetched here), never 'not an object'" ||
  fail "30. listed (rc $rc) got '$v': $(cat "$T/o")"
run DRY_RUN=0 DONE_CLAIM_TO=c-009 DONE_CLAIM_STATE_DIR="$T/st30a"; rc=$?
[ "$rc" = 0 ] && ! grep -qE 'c-97[12] ' "$T/calls.log" && ! grep -qE '^(uf30|nm30)	' "$T/st30a/seen.tsv" 2>/dev/null &&
  pass "30. DRY_RUN=0: no note and no ledger row for either not-checked result" ||
  fail "30. DRY_RUN=0 (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"
rm -f "$SP/done-claim-local-repos.txt"
run DRY_RUN=0 DONE_CLAIM_TO=c-009 DONE_CLAIM_STATE_DIR="$T/st30b"; rc=$?
[ "$rc" = 0 ] && grep -q "c-971 result uf30 .*: sha feedface0301 not an object in any repository" "$T/calls.log" &&
  pass "30. every repo fetched, no list: the same sha alerts 'not an object in any repository' as before" ||
  fail "30. fetched alert (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"

# 31. SPL-7639 (c-001 msg a8136956, n=4 notes at 02:42-02:46Z 12-10:
# c-845, c-763, c-156, c-161, each sha on that live lane's origin/review/...
# branch; cron.log: the 02:40:01Z run flipped all 16 pending results to alert
# while agent-id-retire.sh rewrote registry.tsv in place, under
# registry.tsv.lock, at 02:40:20Z and 02:40:37Z; synthetic here). Fixtures:
# (a) a live lane re-registered by a rotation after its result, (b) the
# registry mid-rewrite (truncated, the lock held), (c) a review/<topic> branch
# with no id sent by that lane (c-845's review/r17-03), (d) an already-judged
# result seen again after a rotation. (b) is the 02:40Z shape: the check read
# the empty file and judged every live lane retired.
SP="$T/spool31"
mkdir -p "$SP"
A31=$(park "lane c-981 work" review/c-981-c002-spl9031-thing)
C31=$(park "lane c-982 topic" review/r17-31)
F31=$(park "finished lane c-984" review/c-984-c002-spl9034-done)
for i in $(seq 1 50); do
  N31=$(rg spl commit-tree -p origin/master -m "c-983 on no branch $i" "origin/master^{tree}")
  [[ "${N31:0:9}" =~ [a-f] ]] && break
done
rg spl fetch -q origin
# reg31 <spawned utc> [lane...]: registry rows of the lanes, default the three live ones
reg31() {
  local l t="$1"
  shift
  (( $# )) || set -- c-981 c-982 c-983
  for l in "$@"; do printf '%s\tclaude\t%%9\t%s\t%s\n' "$l" "$T/wt/c-563" "$t"; done
}
reg31 "$(date -u -d "@$((NOW - 7 * 3600))" +%Y%m%dT%H%M%SZ)" >"$SP/registry.tsv"
msg c-002/archive a31 c-981 c-002 420 "review request: ${A31:0:9}"
msg c-002/archive c31 c-982 c-002 420 "- sha: ${C31:0:9} on review/r17-31"
msg c-002/archive n31 c-983 c-002 420 "done ${N31:0:9}"
msg c-002/archive f31 c-984 c-002 420 "review request: ${F31:0:9}"
# (a) a rotation re-registers c-981 and c-982 minutes ago, 7 h after the results
reg31 "$(date -u -d "@$((NOW - 120))" +%Y%m%dT%H%M%SZ)" c-981 c-982 >>"$SP/registry.tsv"
v31() { for k in a31 c31 n31 f31; do printf '%s=%s ' "$k" "$(verdict $k)"; done; }
run DONE_CLAIM_STATE_DIR="$T/st31"; rc=$?
[ "$rc" = 0 ] && [ "$(v31)" = "a31=pending c31=pending n31=would-alert f31=would-alert " ] &&
  pass "31a/c. a live lane re-registered by a rotation after its result, and one whose sha sits on review/<topic> with no id, are pending; a sha on no branch and a finished lane's review sha still alert" ||
  fail "31a/c (rc $rc) got '$(v31)': $(cat "$T/o")"
# (b) a retire mid-rewrite: registry.tsv truncated while its lock is held
cp "$SP/registry.tsv" "$T/reg31.full"
exec {LK31}>>"$SP/registry.tsv.lock"
flock -x "$LK31"
: >"$SP/registry.tsv"
run DRY_RUN=0 DONE_CLAIM_TO=c-009 DONE_CLAIM_STATE_DIR="$T/st31" DONE_CLAIM_REG_WAIT=1; rc=$?
cp "$T/reg31.full" "$SP/registry.tsv"
flock -u "$LK31"; exec {LK31}>&-
[ "$rc" != 0 ] && ! grep -q '^SEND' "$T/calls.log" && [ ! -s "$T/st31/seen.tsv" ] &&
  grep -q 'registry.tsv.lock' "$T/o" && [ "$(v31)" = "a31= c31= n31= f31= " ] &&
  pass "31b. registry.tsv mid-rewrite (truncated, its lock held past DONE_CLAIM_REG_WAIT): nothing judged, no note, no ledger row" ||
  fail "31b. mid-rewrite (rc $rc) got '$(v31)': $(cat "$T/o") // $(cat "$T/calls.log")"
# (d) judged once; a rotation re-registers every lane; nothing is judged again
run DRY_RUN=0 DONE_CLAIM_TO=c-009 DONE_CLAIM_STATE_DIR="$T/st31"; rc=$?
[ "$rc" = 0 ] && [ "$(grep -c '^SEND' "$T/calls.log")" = 2 ] && grep -q 'c-983 result n31 ' "$T/calls.log" &&
  grep -q "c-984 result f31 .*: sha ${F31:0:9} on review branch origin/review/c-984-c002-spl9034-done, not on master$" "$T/calls.log" &&
  ! grep -qE '^(a31|c31)	' "$T/st31/seen.tsv" &&
  pass "31d. a real run: the sha on no branch and the finished lane's review sha note once; the pending ones go to no ledger" ||
  fail "31d. first real run (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"
reg31 "$(date -u -d "@$NOW" +%Y%m%dT%H%M%SZ)" >>"$SP/registry.tsv"
run DRY_RUN=0 DONE_CLAIM_TO=c-009 DONE_CLAIM_STATE_DIR="$T/st31"; rc=$?
[ "$rc" = 0 ] && ! grep -q '^SEND' "$T/calls.log" && [ "$(v31)" = "a31=pending c31=pending n31= f31= " ] &&
  pass "31d. after a rotation re-registers the lanes, the judged results are not judged again (no second note) and the pending ones stay pending" ||
  fail "31d. after rotation (rc $rc) got '$(v31)': $(cat "$T/o") // $(cat "$T/calls.log")"
# (e) c-003@sat msg a41ae508 (c-295's f2c3f856d8, 9e59d68acd and a-358's
# e6f8865008 on origin/wip/<id>-...): a sha that is only on a wip branch of a
# live lane, pushed from another clone after the check's clone last fetched,
# is pending: the check fetches origin's heads, wip/* too. Control: with
# DONE_CLAIM_FETCH=0 the same sha is no object in the clone and alerts.
git clone -q "$T/spl.git" "$T/spl31e" 2>/dev/null
for i in $(seq 1 50); do
  rg spl31e commit -q --allow-empty -m "lane c-985 wip $i"
  E31=$(rg spl31e rev-parse HEAD)
  [[ "${E31:0:9}" =~ [a-f] ]] && break
done
rg spl31e push -q origin HEAD:refs/heads/wip/c-985-c002-spl9035-thing
reg31 "$(date -u -d "@$NOW" +%Y%m%dT%H%M%SZ)" c-985 >>"$SP/registry.tsv"
msg c-002/archive e31 c-985 c-002 30 "pushed ${E31:0:9} (wip, not landed)"
rg spl cat-file -e "$E31^{object}" 2>/dev/null && fail "31e. control: the check's clone already holds ${E31:0:9}"
run DONE_CLAIM_STATE_DIR="$T/st31e" DONE_CLAIM_FETCH=0; rc=$?
[ "$rc" = 0 ] && [ "$(verdict e31)" = would-alert ] &&
  pass "31e. control: unfetched (DONE_CLAIM_FETCH=0), a sha only on origin's wip/<id>- branch is no object here and would alert" ||
  fail "31e. control (rc $rc) got '$(verdict e31)': $(cat "$T/o")"
run DONE_CLAIM_STATE_DIR="$T/st31e"; rc=$?
[ "$rc" = 0 ] && [ "$(verdict e31)" = pending ] && rg spl cat-file -e "$E31^{object}" 2>/dev/null &&
  pass "31e. the check fetches origin's wip/* heads: a live lane's sha only on origin/wip/<id>-..., unfetched before the run, is pending" ||
  fail "31e. wip fetch (rc $rc) got '$(verdict e31)': $(cat "$T/o")"


# 32. SPL-7639 round 2 (c-001@sat notes 12d48a86, d6b09602 on c-845's results
# 1852e275, 87d5fe92 of 12-18, n=2; synthetic here). The lane was retired
# (workdirs row, branch <id>-rotate) before the check judged them, so its
# review head was no longer pending: (a) a READY naming its review-branch head
# alerted "on review branch ..., not on master": a READY is by definition not
# on the trunk; (b) a LANDED naming its landed trunk sha AND the pre-rebase
# review head alerted on the review head. c-845's pair (04156a4da0 on master,
# 805faae2b0 on review/c-845-r7-brief-review-line): same subject, same 5
# paths, patch-ids differ (a rebase changed a hunk's context), so `git
# cherry` does not match it; the fixture has that shape. Controls: a result
# whose only sha is on no trunk and no branch, and a READY whose head is on
# no branch, still note.
# Round 3 (R7 r2 FAIL a-336@sat msg 82a6518a, W1): a trunk sha beside an
# unlanded one clears nothing unless the unlanded one is that trunk sha's
# pre-rebase head: (w1a) "rebased onto <trunk sha>, landed <sha on no
# branch>" alerts; (w1b) a sha line with a trunk sha and a sha on no branch
# alerts; (w1c) a trunk sha beside a review-branch head of ANOTHER change
# (another subject) alerts; (w1d) a sha line naming the trunk sha and its own
# pre-rebase head alerts (a sha line keeps its rule: every sha on a trunk).
SP="$T/spool32"
mkdir -p "$SP"
git clone -q "$T/spl.git" "$T/spl32" 2>/dev/null
for i in $(seq 1 50); do
  echo "review $i" >"$T/spl32/x32" && echo "y $i" >"$T/spl32/y32" && rg spl32 add x32 y32 && rg spl32 commit -q -m "fix(orc, SPL-9036): head $i"
  H32=$(rg spl32 rev-parse HEAD); [[ "${H32:0:10}" =~ [a-f] ]] && break; rg spl32 reset -q --hard HEAD~1
done
S32="$(rg spl32 log -1 --format=%s HEAD)"
rg spl32 push -q origin HEAD:refs/heads/review/c-986-r7-brief-review-line
rg spl32 reset -q --hard origin/master
for i in $(seq 1 50); do
  echo "z $i" >"$T/spl32/z32" && rg spl32 add z32 && rg spl32 commit -q -m "fix(orc, SPL-9038): another change $i"
  Z32=$(rg spl32 rev-parse HEAD); [[ "${Z32:0:10}" =~ [a-f] ]] && break; rg spl32 reset -q --hard HEAD~1
done
rg spl32 push -q origin HEAD:refs/heads/review/c-987-other-change
rg spl32 reset -q --hard origin/master
for i in $(seq 1 50); do
  echo "landed $i" >"$T/spl32/x32" && echo "y rebased $i" >"$T/spl32/y32" && rg spl32 add x32 y32 && rg spl32 commit -q -m "$S32"
  L32=$(rg spl32 rev-parse HEAD); [[ "${L32:0:10}" =~ [a-f] ]] && break; rg spl32 reset -q --hard HEAD~1
done
rg spl32 push -q origin HEAD:master
for i in $(seq 1 50); do
  X32=$(rg spl32 commit-tree -p HEAD -m "never pushed 32 $i" "HEAD^{tree}"); [[ "${X32:0:10}" =~ [a-f] ]] && break
done
for i in $(seq 1 50); do
  Y32=$(rg spl32 commit-tree -p HEAD -m "never pushed READY 32 $i" "HEAD^{tree}"); [[ "${Y32:0:10}" =~ [a-f] ]] && break
done
# both commits reach the check's clone as objects on no branch: pushed, fetched, deleted, pruned
rg spl32 push -q origin "$X32:refs/heads/tmp32x" "$Y32:refs/heads/tmp32y" && rg spl fetch -q origin &&
  rg spl32 push -q origin :refs/heads/tmp32x :refs/heads/tmp32y && rg spl fetch -q -p origin
[ "$(rg spl32 show "$H32" | git patch-id --stable | cut -d' ' -f1)" != "$(rg spl32 show "$L32" | git patch-id --stable | cut -d' ' -f1)" ] &&
  [ "$(rg spl32 log -1 --format=%s "$L32")" = "$S32" ] && [ "$(rg spl32 log -1 --format=%s "$Z32")" != "$S32" ] &&
  [ -z "$(rg spl32 cherry origin/master "$H32" "$H32^" | grep '^-')" ] &&
  pass "32. control: the review head and its landed rebase share subject and paths, not the patch-id (git cherry: no match); the other review head has another subject" ||
  fail "32. control: fixture"
: >"$SP/registry.tsv"
printf '# path\tkind\tagent\tbox\tbranch\tfinished_at\n%s\n%s\n' "$T/wt/c-563	worktree	c-986	box-a	c-986-rotate	$(iso "$NOW")" \
  "$T/wt/c-563	worktree	c-987	box-a	c-987-c002-spl9037-thing	$(iso "$NOW")" >"$SP/workdirs.tsv"
msg c-002/archive r32 c-986 c-002 560 "READY SPL-9036 (bug: x). Review result so far: none (asks for a fresh R7).
- Head: \`$H32\` on \`review/c-986-r7-brief-review-line\` (rebased on origin/master)."
msg c-002/archive l32 c-986 c-002 240 "LANDED SPL-9036: $L32 on origin/master (review head ${H32:0:10} rebased; FETCH --landed: LANDED). Closes SPL-9036."
msg c-002/archive n32 c-987 c-002 240 "LANDED SPL-9037: ${X32:0:10} on origin/master."
msg c-002/archive y32 c-987 c-002 240 "READY SPL-9037: head ${Y32:0:10} for the R7."
msg c-002/archive w1a c-987 c-002 240 "rebased onto ${L32:0:10}, landed ${X32:0:10}"
msg c-002/archive w1b c-987 c-002 240 "sha: ${L32:0:10} ${X32:0:10}"
msg c-002/archive w1c c-987 c-002 240 "LANDED SPL-9038: ${L32:0:10} on origin/master, also ${Z32:0:10}"
msg c-002/archive w1d c-986 c-002 240 "sha: ${L32:0:10} ${H32:0:10}"
k32="r32 l32 n32 y32 w1a w1b w1c w1d"
v32() { for k in $k32; do printf '%s=%s ' "$k" "$(verdict $k)"; done; }
run DRY_RUN=0 DONE_CLAIM_TO=c-009 DONE_CLAIM_STATE_DIR="$T/st32"; rc=$?
[ "$rc" = 0 ] && [ "$(v32)" = "r32=review l32=landed n32=alert y32=alert w1a=alert w1b=alert w1c=alert w1d=alert " ] &&
  ! grep -qE 'c-986 result (r32|l32) ' "$T/calls.log" && [ "$(grep -c '^SEND' "$T/calls.log")" = 6 ] &&
  grep -q "c-987 result n32 .*: sha ${X32:0:10} not in the repository" "$T/calls.log" &&
  grep -q "c-987 result w1a .*: sha ${X32:0:10} not in the repository" "$T/calls.log" &&
  grep -q "c-987 result w1b .*: sha ${X32:0:10} not in the repository" "$T/calls.log" &&
  grep "c-987 result w1c " "$T/calls.log" | grep "${Z32:0:10}" >/dev/null && ! grep "c-987 result w1c " "$T/calls.log" | grep "${L32:0:10}" >/dev/null &&
  grep "c-986 result w1d " "$T/calls.log" | grep "${H32:0:10}" >/dev/null &&
  pass "32. a retired lane's READY naming its review-branch head is verdict review (no note), its LANDED naming a trunk sha and its own pre-rebase review head (same subject and paths) is landed (no note); a result whose only sha is on no trunk, a READY whose head is on no branch, a trunk sha beside a sha on no branch (prose or sha line), beside another change's review head, or a sha line with a pre-rebase head, still note" ||
  fail "32 (rc $rc) got '$(v32)': $(cat "$T/o") // $(cat "$T/calls.log")"

# 33. SPL-9988 (467 of 523 notes in 48 h only said "names no sha"): with the
# switch on, a job that commits nothing is no-code, a live coding lane is asked
# itself, and only its silence (or a gone lane, no brief, no Kind:) is a note.
SP="$T/spool33" ST33="$T/st33" NOW=$(date +%s)
U33=$(rg spl commit-tree -p HEAD -m "never pushed 33, on no branch" "HEAD^{tree}")
mkdir -p "$SP"
utc() { date -u -d "@$1" +%Y%m%dT%H%M%SZ; }
# brief33 <dir under the spool root> <title> [Kind]
brief33() { mkdir -p "$SP/$1/lifetime" "$SP/$1/outbox"; printf '# %s\n\n%s\n' "$2" "${3:+Kind: $3}" >"$SP/$1/lifetime/brief.md"; }
for l in "601 specs_and_docs" "602 complex_coding" "603 simple_coding" "605 " "606 complex_coding" "607 complex_coding" "608 tests" "610 complex-coding"; do
  brief33 "c-${l% *}" "Lane brief: a job" "${l#* }"
  printf 'c-%s\tclaude\t%%1\t%s\t%s\n' "${l% *}" "$T/wt/c-563" "$(utc $((NOW - 7200)))"
done >"$SP/registry.tsv"
brief33 c-604 "R7 of SPL-1, CODE half" complex_coding
printf 'c-604\tclaude\t%%1\t%s\t%s\n' "$T/wt/c-563" "$(utc $((NOW - 7200)))" >>"$SP/registry.tsv"
# c-609: a coding lane that left; c-606's id was a mail seat before (the older result is that one's)
brief33 ".retired/c-609.$(utc $((NOW - 9000)))" "Lane brief: a job" complex_coding
brief33 ".retired/c-606.$(utc $((NOW - 20000)))" "Lane brief: mail" orchestration
msg c-002/inbox docs33  c-601 c-002 30 "the plan is written"
msg c-002/inbox docsha  c-601 c-002 30 "landed $U33"
msg c-002/inbox code33  c-602 c-002 30 "done, all green"
msg c-002/inbox cc33    c-602 c-001 29 "copy: done, all green"
msg c-002/inbox false33 c-603 c-002 30 "done, landed $U33"
msg c-002/inbox r7half  c-604 c-002 30 "SPL-1 R7 CODE half: PASS $U33"
msg c-002/inbox nokind  c-605 c-002 30 "done, all green"
msg c-002/inbox reused  c-606 c-002 200 "mail sent"
msg c-002/inbox block33 c-607 c-002 30 "BLOCKED BY c-1 IN SPL-1, BECAUSE x"
msg c-002/inbox pass33  c-608 c-002 30 "PASS: the numbers hold"
msg c-002/inbox gone33  c-609 c-002 30 "done, all green"
msg c-002/inbox badkind c-610 c-002 30 "done, all green"
msg c-002/inbox nobrief c-611 c-002 30 "done, all green"
msg c-002/inbox silent  c-603 c-002 30 "done, all green"
k33="docs33 docsha code33 cc33 false33 r7half nokind reused block33 pass33 gone33 badkind nobrief silent"
v33() { for k in $k33; do printf '%s=%s ' "$k" "$(verdict $k)"; done; }
run33() { run SPOOL_DONE_CLAIM_QUIET=on DONE_CLAIM_TO=c-009 DONE_CLAIM_STATE_DIR="$ST33" "$@"; }
run33; rc=$?
[ "$rc" = 0 ] && [ "$(verdict code33) $(verdict docs33)" = "would-ask no-code" ] && [ ! -s "$T/calls.log" ] && [ ! -e "$ST33" ] &&
  pass "33a. dry run: would-ask and no-code, nothing sent, nothing written" || fail "33a (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"
run33 DRY_RUN=0 DONE_CLAIM_NOW= SEND_NAP=1.1; rc=$? # the real clock moves on between two results
want="docs33=no-code docsha=alert code33=asked cc33=asked false33=alert r7half=no-code nokind=alert reused=no-code block33=alert pass33=no-code gone33=alert badkind=alert nobrief=alert silent=asked "
[ "$rc" = 0 ] && [ "$(v33)" = "$want" ] && [ "$(grep -c '^docs33	no-code	' "$ST33/seen.tsv")" = 1 ] && ! grep -q '^code33	' "$ST33/seen.tsv" &&
  [ "$(grep -c '^SEND c-602 dispatch-b61851fb done-claim check: your result code33 .* names no sha$' "$T/calls.log")" = 1 ] &&
  [ "$(grep -c '^SEND c-60[0-9] ' "$T/calls.log")" = 2 ] && [ "$(grep -c '^SEND c-009 ' "$T/calls.log")" = 7 ] && ! grep -qE 'SEND c-009 .*(docs33|code33|cc33|r7half|reused|pass33) ' "$T/calls.log" &&
  grep -q "^SEND c-009 .*c-603 result false33 .*: sha $U33 not in the repository" "$T/calls.log" &&
  grep -q 'WARN no brief found for c-611' "$T/o" && grep -q "WARN .*c-605/lifetime/brief.md has no known Kind" "$T/o" &&
  pass "33b. a docs lane, a review seat naming its sha, a PASS and an older generation's mail job are no-code (ledger, no note); a live coding lane is asked once on its own task, the holder not; a sha not on trunk, no brief, no known Kind, a blocker and a lane that left still reach the holder" ||
  fail "33b (rc $rc) got '$(v33)': $(cat "$T/o") // $(cat "$T/calls.log")"
# the next round: c-602 answered "no commit", c-603 only sent a bare result again
msg c-602/outbox ans33 c-602 c-002 -1 "no commit: the lane only measured"
msg c-603/outbox bare33 c-603 c-002 -1 "still done"
run33 DRY_RUN=0 DONE_CLAIM_NOW=$((NOW + 300)); rc=$?
[ "$rc" = 0 ] && [ "$(verdict code33) $(verdict cc33) $(verdict silent)" = "answered answered alert" ] &&
  [ "$(grep -c '^SEND' "$T/calls.log")" = 1 ] && grep -q '^SEND c-009 .*c-603 result silent ' "$T/calls.log" &&
  pass "33c. the next round: an answer closes the ask with no note; a lane that gave none is the holder's note, never asked twice" ||
  fail "33c (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"
run33 SPOOL_DONE_CLAIM_QUIET=off DRY_RUN=0 DONE_CLAIM_STATE_DIR="$T/st33off"; rc=$?
[ "$rc" = 0 ] && ! grep -qE '	(no-code|asked|answered)	' "$T/o" && [ "$(verdict docs33) $(verdict code33)" = "alert alert" ] && ! grep -q '^SEND c-60' "$T/calls.log" &&
  pass "33d. switched off: every one is the holder's note, as before" || fail "33d (rc $rc): $(cat "$T/o") // $(cat "$T/calls.log")"
run33 SPOOL_DONE_CLAIM_QUIET=maybe DONE_CLAIM_STATE_DIR="$T/st33e"; rc=$?
[ "$rc" = 0 ] && [ "$(grep -c "WARN SPOOL_DONE_CLAIM_QUIET .* is 'maybe'" "$T/o")" = 1 ] && [ "$(verdict docs33)" = would-alert ] &&
  pass "33e. a switch that is neither on nor off is one WARN and the rule stays off" || fail "33e (rc $rc): $(cat "$T/o")"

# 35. SPL-10288: the cost of a run, counted, never timed: each process the check
# forks (a distinct BASHPID in the xtrace) over case 33's 14 results, dry run
# (1102 before, 423 with the box paths derived anew), and each nap of a send.
SNIPPET='exec 7>"$XT35"; BASH_XTRACEFD=7; PS4='"'"'+$BASHPID '"'"'; set -x; do_spl_done_claim_check' \
  in_orc SPOOL_ROOT="$SP" DONE_CLAIM_REPO_DIRS="$T/spl $T/other" DONE_CLAIM_STATE_DIR="$T/st35" DONE_CLAIM_BOX=box-a \
  DONE_CLAIM_NOW="$NOW" SPOOL_DONE_CLAIM_QUIET=off XT35="$T/xt35" >"$T/o" 2>&1; rc=$?
n35="$(sed -nE 's/^\++([0-9]+) .*/\1/p' "$T/xt35" | sort -u | wc -l)"
[ "$rc" = 0 ] && [ "$(verdict code33)" = would-alert ] && [ "$n35" -gt 50 ] && [ "$n35" -le 400 ] && [ "$(wc -l <"$T/calls.log.naps")" = 2 ] &&
  pass "35. SPL-10288: 14 results are judged with $n35 forks (at most 400); only the two asks of case 33b nap" ||
  fail "35. cost (rc $rc): $n35 forks for 14 results, want 51..400; naps $(xargs <"$T/calls.log.naps"): $(tail -3 "$T/o")"
exit "$fails"
