#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the land train (spec 206 F3 row R10, SPL-8222): do_spl_land_train
# on a temp bare origin, a fake spool (the lease, the holder's outbox,
# dispatch/automation.log, the lanes' lifetime dirs), entries made by the real
# do_spl_land_queue (R09), a stub gate (red when the tree holds a red-* file,
# each call logged with its tree) and a stub send-back (each call logged).
#   1. two GO'd lanes: show and the dry run change nothing; the run lands
#      both with ONE gate and ONE push, the pushed tree is the gated one, the
#      committer is the author, each lane's pushes.log holds its own range,
#      the entries and the land slot are released; one entry waits for
#      LAND_TRAIN_WAIT_S, then leaves alone
#   2. RED: a red stack pushes: three lanes, the middle one red -> bisect
#      sends back exactly that lane with its FAIL line, the other two land,
#      and the rebuilt rest is gated on its own tree before its push
#   3. RED: an unreviewed commit in the stack is pushed: a forged entry (no
#      PASS row, pushed past the hook) and a GO'd lane stacked on its commit
#      -> both sent back, neither commit on master; an empty commit in a GO'd
#      range -> sent back by the S1 matcher
#   4. a conflict with the stack stops that lane (owner rule, msg c97fc3b0):
#      the send-back names the file, the commit and its issue key; the other lands
#   5. the holder on another machine, a stale lease -> SKIP, nothing touched,
#      and a run fetches nothing first (the cron row ticks on every box)
#   6. a master moved during the push -> the train is rebuilt and lands,
#      never forced
#   7. S8: a second migration waits for the next train; fix / revert ranges
#      ride first; LAND_TRAIN_MAX caps a train; a bad cnf value is FATAL
#   8. SPL-8365: a train run keeps the entry of a live worktree under a folder
#      it cannot see (a repo-wide prune dropped it) and removes its own scratch
#   9. SPL-9450, RED: a run killed between its push and its releases (the
#      origin's post-receive hook SIGKILLs the train's shell once master
#      moved): both patches are on master, neither entry is released nor
#      recorded; the next pass reads the journal's top on master as landed:
#      both entries released as landed-<top>, each lane's range recorded
#      once, nobody sent back, master not pushed again
#  10. SPL-9450 (review r1 T1): a run killed BEFORE its push left a journal
#      whose top is not on master -> no entry is released for it, the entry
#      stays queued, lands for real in that pass, nobody is sent back
#  11. SPL-9450, a lane of another box (its own spool root lb, the lease held
#      on tb): its enqueue says `queued, NOT checked`; with its GO on tb the
#      train lands it; RED a forged one (no GO anywhere) is queued the same
#      way, and the train sends it back: it does not land
#  12. SPL-9450 (review r1 W3, r2 W1): RED a FAIL verdict newer than the PASS
#      (verdicts.log) -> the train sends it back, it does not land
#  13. SPL-9450, the dispatch seats swap the lease between the enqueue and
#      the train (c-003 sent the GO, c-002 holds now): the entry lands
#  14. SPL-9450, the lease moved to this box from another one: the GO is not
#      here -> sent back with that reason, never stacked
#  15. SPL-9450, a lander (its go the review msg, a LANDER row) lands
#  16. SPL-9450 (review r1 T2, N1), two spool roots: a lane of lb pushes its
#      GO'd sha (LAND_TRAIN=1), the train on tb lands it with another lane's
#      change above it -> the release names the entry's own range, and the
#      lane's PUSH_CMD=status on lb exits 0 with `PUSHED <its own top>` and
#      its own range=, written once into its pushes.log, where its other
#      readers find it (Rule 2's ranges, the lane end post, the lane issue's
#      landed check); nothing is recorded for the same id on tb
#  17. SPL-9450 (review r1 W4, r2 N2): RED an off-box lane sent back (a
#      conflict) gets the reject as <id>@lb on its GO's task, its phase row on
#      lb reads build, and its status on lb reads REFUSED; an off-box lander
#      (no GO, its box from lease.conf's boxes) sent back for a newer FAIL
#      gets it as <id>@lb on its own <task>-land, its status there REFUSED
#  18. SPL-9450 (rewrite r1 N1, N4): RED a run killed after its first release:
#      the next pass finishes the second one at once, though it is one young
#      entry no train would leave for, and lands no young entry with it
#  19. SPL-9450 (rewrite r1 N1): RED a release refused after the push keeps
#      the journal (in the push step and in the replay); nobody is sent back,
#      a later pass releases the entry as landed
#  20. SPL-9450 (rewrite r1 N4): RED a journal of a landed push that is
#      unreadable or has a cut line: GAVE-UP, kept, nothing sent back or
#      landed; a journal cut before its push (a cut top): the entry lands
#  21. SPL-9450 (rewrite r1 W2): RED a half-written or unreadable
#      verdicts.log: the entry stays queued, not landed, not sent back; the
#      log whole again: it lands
#  22. SPL-9450: RED a push cut off after master moved (git push fails, the
#      patch is on master): the next pass releases the entry as landed
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
unset AGENT_ID LAND_QUEUE_CMD LAND_QUEUE_GO LAND_QUEUE_SHA LAND_QUEUE_LANE LAND_QUEUE_SEQ LAND_QUEUE_REMOTE \
  LAND_TRAIN_CMD LAND_TRAIN_MAX LAND_TRAIN_WAIT_S LAND_TRAIN_RETRIES LAND_TRAIN_REMOTE LAND_TRAIN_STATE \
  LAND_TRAIN_GATE_CMD LAND_TRAIN_SEND_CMD LAND_TRAIN_NOW LEASE_MACHINE LEASE_STALE SPL_PREPUSH_OVERRIDE SPL_CNF
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH GIT_COMMON_DIR GIT_PREFIX 2>/dev/null || true
export IN_ORC_RUN="spl-land-train spl-land-queue spl-land-slot spl-dispatch-lease spl-accepted-close spl-done-claim-check spl-push-master"
SR="$T/spool" BX=tb
export SPOOL_ROOT="$SR" SPOOL_BOX_TAG="$BX"
mkdir -p "$SR/dispatch" "$SR/c-003/outbox" "$T/tmp" "$T/nohooks"
: >"$SR/dispatch/automation.log"
lease() { printf '%s %s\n' "$1" "$(($(date +%s) - ${2:-0}))" >"$SR/dispatch/lease"; }
lease c-003

B="$T/origin.git"
G=(-c user.name=lane -c user.email=lane@example.com -c init.defaultBranch=master -c advice.detachedHead=false)
git "${G[@]}" init -q --bare "$B"
git "${G[@]}" clone -q "$B" "$T/train" 2>/dev/null
git -C "$T/train" config core.hooksPath "$T/nohooks"
printf 'one\ntwo\nthree\n' >"$T/train/base.txt"; git -C "$T/train" add base.txt; git -C "$T/train" "${G[@]}" commit -qm base
git -C "$T/train" push -q origin HEAD:master

# The stub gate: red when the tree holds a red-* file; one line per call.
cat >"$T/gate.sh" <<EOF
#!/bin/bash
t="\$(git -C "\$1" rev-parse HEAD^{tree})"
if compgen -G "\$1/red-*" >/dev/null; then echo "GATE \$t FAIL" >>"$T/gate.log"; echo "FAIL: orc part: planted red \$(ls "\$1" | grep red-)"; exit 1; fi
echo "GATE \$t PASS" >>"$T/gate.log"
EOF
printf '#!/bin/bash\necho "SEND $*" >>"%s/send.log"\n' "$T" >"$T/send.sh"
: >"$T/gate.log"; : >"$T/send.log"

uuid() { printf '%08x-0000-4000-8000-%012x\n' "$1" "$1"; }
N=0
# go <to> <sha>: a GO from the holder in its outbox; its id in GO_ID
go() {
  local id; N=$((N + 1)); id="$(uuid "$N")"; GO_ID="$id"
  printf '{"body":"GO %s","files":[],"from":"c-003","kind":"task","msg_id":"%s","task_id":"dispatch-t%s","to":"%s","ts":"2026-12-16T07:07:06Z","v":1}' \
    "$2" "$id" "$N" "$1" >"$SR/c-003/outbox/20261216T070706Z--c-003--go-${id:0:8}.json"
}
passrow() { echo "PASS 2026-12-16T07:07:08Z $(uuid 9$N) dispatch-t$N $1 g-525 $2" >>"$SR/dispatch/automation.log"; }
# lanewt <id> [on]: a fresh lane clone on origin/master (or on <on>); prints its dir
lanewt() {
  local d="$T/wt-$1-$RANDOM"
  git "${G[@]}" clone -q "$B" "$d" 2>/dev/null
  git -C "$d" config core.hooksPath "$T/nohooks"; git -C "$d" config user.name lane; git -C "$d" config user.email lane@example.com
  [[ -n "${2:-}" ]] && { git -C "$d" fetch -q origin "+refs/heads/review/*:refs/remotes/origin/review/*"; git -C "$d" checkout -q --detach "$2"; }
  mkdir -p "$SR/$1/lifetime"
  echo "$d"
}
# commit <dir> <file> <content> [subject]: prints the new sha
commit() {
  mkdir -p "$(dirname "$1/$2")"; printf '%s\n' "$3" >"$1/$2"; git -C "$1" add "$2"; git -C "$1" commit -qm "${4:-feat(x, SPL-1): $2}"
  git -C "$1" rev-parse HEAD
}
# enqueue <dir> <id> <sha> [nopass]: review branch pushed, GO + PASS row, the real enqueue
enqueue() {
  git -C "$1" push -q -f origin "$3:refs/heads/review/$2"
  go "$2" "$3"; [[ -n "${4:-}" ]] || passrow "$2" "$3"
  local o
  o="$(SNIPPET='cd "$WT" && do_spl_land_queue' in_orc WT="$1" LAND_QUEUE_CMD=enqueue LAND_QUEUE_GO="$GO_ID" AGENT_ID="$2" DRY_RUN=0 2>&1)"
  [[ "$o" == *"as land queue entry"* || -n "${4:-}" ]] || echo "SETUP: enqueue of $2 ${3:0:12} failed: $(tail -n 1 <<<"$o")" >&2
}
train() {  # [VAR=value]... -> the action's output
  SNIPPET='cd "$WT" && do_spl_land_train' in_orc WT="$T/train" LAND_TRAIN_GATE_CMD="bash $T/gate.sh" \
    LAND_TRAIN_SEND_CMD="bash $T/send.sh" LAND_TRAIN_STATE="$T/lt" TMPDIR="$T/tmp" LAND_SLOT_POLL_S=1 "$@" 2>&1
}
has() { grep -qF -- "$2" <<<"$3" && pass "$1" || { fail "$1"; printf '%s\n' "$3" | sed 's/^/    | /' | tail -n 15; }; }
lacks() { grep -qF -- "$2" <<<"$3" && { fail "$1"; printf '%s\n' "$3" | sed 's/^/    | /' | tail -n 15; } || pass "$1"; }
master() { git -C "$T/train" ls-remote "$B" refs/heads/master | cut -f1; }
on_master() {  # <sha>: 0 when its patch is on origin's master
  git -C "$T/train" fetch -q origin master
  git -C "$T/train" merge-base --is-ancestor "$1" FETCH_HEAD 2>/dev/null && return 0
  [[ "$(git -C "$T/train" cherry FETCH_HEAD "$1" "$1^" 2>/dev/null)" == -* ]]
}
released() { [[ -n "$(git -C "$T/train" ls-remote "$B" "refs/land-queue/$1-done")" ]]; }
pid() { git -C "$T/train" show "$1" | git patch-id --stable | cut -d' ' -f1; }

# 1. two GO'd lanes land in one train
WA="$(lanewt c-101)"; A="$(commit "$WA" a.txt a)"; enqueue "$WA" c-101 "$A"
WB="$(lanewt c-102)"; Bc="$(commit "$WB" b.txt b)"; enqueue "$WB" c-102 "$Bc"
M0="$(master)"
out="$(train)"
has "1. show lists the queue" "land queue 000002 queued c-102@$BX" "$out"
has "1. show says the train leaves" "land train: leaves with 2 of 2 queued" "$out"
out="$(train LAND_TRAIN_CMD=run)"
has "1. run is a dry run unless DRY_RUN=0" "DRY_RUN would take 000001" "$out"
[[ "$(master)" == "$M0" && ! -s "$T/gate.log" ]] && pass "1. the dry run pushed and gated nothing" || fail "1. the dry run changed something"
out="$(train LAND_TRAIN_CMD=run DRY_RUN=0)"
has "1. the train lands both" "LANDED LAND-TRAIN: " "$out"
on_master "$A" && on_master "$Bc" && pass "1. both lanes' patches are on master" || fail "1. a lane is missing on master"
[[ "$(wc -l <"$T/gate.log")" == 1 ]] && pass "1. ONE gate for two lanes" || { fail "1. gate calls: $(wc -l <"$T/gate.log")"; cat "$T/gate.log"; }
T1="$(git -C "$T/train" rev-parse "$(master)^{tree}")"
grep -qx "GATE $T1 PASS" "$T/gate.log" && pass "1. the pushed tree is the gated one" || fail "1. the pushed tree $T1 was not gated"
[[ "$(git -C "$T/train" log -2 --no-mailmap --format='%ae %ce' FETCH_HEAD | sort -u)" == "lane@example.com lane@example.com" ]] &&
  pass "1. committer = author on the rebased commits" || fail "1. the committer is not the author"
r1="$(awk '{print $2}' "$SR/c-101/lifetime/push-master/pushes.log" 2>/dev/null)"; r2="$(awk '{print $2}' "$SR/c-102/lifetime/push-master/pushes.log" 2>/dev/null)"
[[ "$r1" == "$M0.."* && "${r2%%..*}" == "${r1##*..}" && "${r2##*..}" == "$(master)" ]] && pass "1. each lane's pushes.log holds its own range" || fail "1. pushes.log ranges: '$r1' '$r2'"
[[ "$(pid "${r1##*..}")" == "$(pid "$A")" ]] && pass "1. c-101's range is exactly its GO'd patch" || fail "1. c-101's range is another patch"
released 000001 && released 000002 && pass "1. both entries released" || fail "1. an entry is not released"
lacks "1. the land slot is released" "land slot 0" "$(SNIPPET='cd "$WT" && do_spl_land_slot' in_orc WT="$T/train" 2>&1)"
WC="$(lanewt c-106)"; C1="$(commit "$WC" c1.txt c1)"; enqueue "$WC" c-106 "$C1"
out="$(train LAND_TRAIN_CMD=run DRY_RUN=0 LAND_TRAIN_WAIT_S=300)"
has "1. one entry waits for LAND_TRAIN_WAIT_S" "land train: waits, 1 entry" "$out"
out="$(train LAND_TRAIN_CMD=run DRY_RUN=0 LAND_TRAIN_NOW=$(( $(date +%s) + 301 )))"
has "1. after LAND_TRAIN_WAIT_S it leaves alone" "LANDED LAND-TRAIN: " "$out"

# 2. RED: a red stack must not push; the culprit, and only it, goes back
: >"$T/gate.log"; : >"$T/send.log"
WC="$(lanewt c-103)"; C="$(commit "$WC" c.txt c)"; enqueue "$WC" c-103 "$C"
WD="$(lanewt c-104)"; D="$(commit "$WD" red-d.txt d)"; enqueue "$WD" c-104 "$D"
WE="$(lanewt c-105)"; E="$(commit "$WE" e.txt e)"; enqueue "$WE" c-105 "$E"
out="$(train LAND_TRAIN_CMD=run DRY_RUN=0)"
has "2. the train lands the rest" "LANDED LAND-TRAIN: " "$out"
git -C "$T/train" fetch -q origin master
[[ -z "$(git -C "$T/train" ls-tree --name-only FETCH_HEAD red-d.txt)" ]] && pass "2. the red tree never reached master" || fail "2. red-d.txt is on master"
on_master "$C" && on_master "$E" && pass "2. the two green lanes landed" || fail "2. a green lane did not land"
[[ "$(grep -c . "$T/send.log")" == 1 ]] && grep -q -- '--to c-104 --kind reject --task dispatch-t' "$T/send.log" &&
  pass "2. exactly the culprit c-104 was sent back" || { fail "2. the send-backs are wrong"; cat "$T/send.log"; }
has "2. the send-back carries the FAIL line" "FAIL: orc part: planted red red-d.txt" "$(cat "$T/send.log")"
T2="$(git -C "$T/train" rev-parse "FETCH_HEAD^{tree}")"
grep -qx "GATE $T2 PASS" "$T/gate.log" && pass "2. the rebuilt rest was gated on its own tree before its push" || { fail "2. the pushed tree $T2 had no gate"; cat "$T/gate.log"; }
(( $(wc -l <"$T/gate.log") <= 4 )) && pass "2. top + log2 N bisect + rebuilt: at most 4 gates" || fail "2. $(wc -l <"$T/gate.log") gates"
released 000005 && pass "2. the culprit's entry is released" || fail "2. the culprit's entry stays queued"

# 3. RED: an unreviewed commit must never ride under another lane's GO
: >"$T/send.log"; M3="$(master)"
WG="$(lanewt c-107)"; G1="$(commit "$WG" g.txt g)"; enqueue "$WG" c-107 "$G1" nopass
lacks "3. setup: the action refuses the entry with no PASS row" "000007" "$(git -C "$T/train" ls-remote "$B" 'refs/land-queue/*')"
EG="$(git -C "$WG" -c user.name=x -c user.email=x@x commit-tree "$(git -C "$WG" mktree </dev/null)" -m "land-queue 000007" \
  -m "lane: $(SNIPPET="_spl_land_slot_owner c-107@$BX" in_orc 2>/dev/null)
sha: $G1
go: $(uuid "$N")
at: 1")"
git -C "$WG" push -q origin "$EG:refs/land-queue/000007"
WF="$(lanewt c-108 "origin/review/c-107")"; F1="$(commit "$WF" f.txt f)"; enqueue "$WF" c-108 "$F1"
WH="$(lanewt c-109)"; commit "$WH" h.txt h >/dev/null; git -C "$WH" commit -q --allow-empty -m "chore(x, SPL-1): empty"; H2="$(git -C "$WH" rev-parse HEAD)"
enqueue "$WH" c-109 "$H2"
out="$(train LAND_TRAIN_CMD=run DRY_RUN=0)"
[[ "$(master)" == "$M3" ]] && pass "3. nothing landed" || fail "3. master moved: $(git -C "$T/train" log --oneline "$M3..$(master)" | paste -sd';')"
grep -q -- '--to c-107 .*automation.log has no PASS row' "$T/send.log" && pass "3. the forged entry is refused again by the train" || fail "3. the forged entry was not refused"
grep -q -- '--to c-108 .*carries the commits of entry 000007' "$T/send.log" && pass "3. the lane stacked on it is sent back" || { fail "3. c-108 not sent back for 000007"; cat "$T/send.log"; }
grep -q -- '--to c-109 .*S1: .*is empty' "$T/send.log" && pass "3. an empty commit in a GO'd range: the S1 matcher sends it back" || { fail "3. c-109 not sent back by S1"; cat "$T/send.log"; }
released 000007 && released 000008 && released 000009 && pass "3. the three entries are released" || fail "3. an entry stays queued"

# 4. a conflict with the stack
: >"$T/send.log"
WI="$(lanewt c-110)"; I1="$(commit "$WI" base.txt "$(printf 'one\nTWO-i\nthree')")"; enqueue "$WI" c-110 "$I1"
WJ="$(lanewt c-111)"; J1="$(commit "$WJ" base.txt "$(printf 'one\nTWO-j\nthree')")"; enqueue "$WJ" c-111 "$J1"
out="$(train LAND_TRAIN_CMD=run DRY_RUN=0)"
on_master "$I1" && pass "4. the first lane lands" || fail "4. c-110 did not land"
grep -q -- '--to c-111 .*CONFLICT, your lane stops' "$T/send.log" && pass "4. the conflicting lane is stopped" || { fail "4. c-111 not stopped"; printf '%s\n' "$out" | tail -n 8; }
has "4. the stop names the file and the commit it conflicts with, with its issue" "in base.txt with ${I1:0:7} (SPL-1)" "$(cat "$T/send.log")"
has "4. the stop tells the lane to fix it in its own issue after reading that one" "within the scope of your own issue, after reading the issue of the commit it conflicts with" "$(cat "$T/send.log")"

# 5. not the holder's machine
WK="$(lanewt c-112)"; K1="$(commit "$WK" k.txt k)"; enqueue "$WK" c-112 "$K1"
WL="$(lanewt c-113)"; L1="$(commit "$WL" l.txt l)"; enqueue "$WL" c-113 "$L1"
M5="$(master)"
lease c-003@far-box
has "5. the holder on another machine -> SKIP" "SKIP LAND-TRAIN: the dispatch lease is held by c-003@far-box on another machine" "$(train LAND_TRAIN_CMD=run DRY_RUN=0 GIT_TRACE="$T/trace5.log")"
lacks "5. off the holder's machine a run fetches nothing" "built-in: git fetch" "$(cat "$T/trace5.log" 2>/dev/null)"
lease c-003 999
has "5. a stale lease -> SKIP" "SKIP LAND-TRAIN: no live dispatch lease holder" "$(train LAND_TRAIN_CMD=run DRY_RUN=0)"
lease c-003
[[ "$(master)" == "$M5" ]] && ! released 000012 && pass "5. nothing touched" || fail "5. a skipped train changed something"

# 6. master moves during the push: rebuilt, never forced
mkdir -p "$T/racehooks"
WX="$(lanewt c-199)"; X1="$(commit "$WX" x.txt x)"
cat >"$T/racehooks/pre-push" <<EOF
#!/bin/bash
while read -r _ _ r _; do [[ "\$r" == refs/heads/master ]] && hit=1; done
if [[ -n "\${hit:-}" && ! -e "$T/raced" ]]; then : >"$T/raced"; env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE -u GIT_COMMON_DIR git -C "$WX" push -q origin HEAD:master; fi
exit 0
EOF
chmod +x "$T/racehooks/pre-push"
git -C "$T/train" config core.hooksPath "$T/racehooks"
out="$(train LAND_TRAIN_CMD=run DRY_RUN=0)"
git -C "$T/train" config core.hooksPath "$T/nohooks"
has "6. a moved master rebuilds the train" "moved during the push: rebuild the train" "$out"
has "6. the rebuilt train lands" "LANDED LAND-TRAIN: " "$out"
on_master "$X1" && on_master "$K1" && on_master "$L1" && pass "6. the racer's commit and both lanes are on master (no force)" || fail "6. a commit was lost"

# 7. S8, fix / revert first, LAND_TRAIN_MAX, the cnf
WM="$(lanewt c-114)"; M1="$(commit "$WM" csi-spl-rdb/src/sql/postgres/spool-hub/0900_a.sql "select 1;")"; enqueue "$WM" c-114 "$M1"
WN="$(lanewt c-115)"; N1="$(commit "$WN" csi-spl-rdb/src/sql/postgres/spool-hub/0901_b.sql "select 2;")"; enqueue "$WN" c-115 "$N1"
WO="$(lanewt c-116)"; O1="$(commit "$WO" o.txt o "fix(x, SPL-1): the fix")"; enqueue "$WO" c-116 "$O1"
out="$(train LAND_TRAIN_CMD=run)"
[[ "$(grep 'DRY_RUN would take' <<<"$out" | sed -n 1p)" == *" c-116@"* ]] && pass "7. a fix range rides first" || { fail "7. the fix is not first"; grep 'would take' <<<"$out"; }
has "7. LAND_TRAIN_MAX caps the train" "DRY_RUN would take" "$(train LAND_TRAIN_CMD=run LAND_TRAIN_MAX=1)"
[[ "$(train LAND_TRAIN_CMD=run LAND_TRAIN_MAX=1 | grep -c 'would take')" == 1 ]] && pass "7. LAND_TRAIN_MAX=1 takes one entry" || fail "7. LAND_TRAIN_MAX=1 took more"
out="$(train LAND_TRAIN_CMD=run DRY_RUN=0)"
has "7. a second migration waits for the next train" "waits for the next train: a second migration" "$out"
on_master "$M1" && on_master "$O1" && ! on_master "$N1" && pass "7. one migration landed, the second is still queued" || fail "7. the migrations did not land one per train"
out="$(train LAND_TRAIN_CMD=run DRY_RUN=0 LAND_TRAIN_NOW=$(( $(date +%s) + 301 )))"
on_master "$N1" && pass "7. the second migration lands in the next train" || fail "7. the second migration did not land"
printf 'env:\n  land_train:\n    max: zero\n' >"$T/bad.yaml"
has "7. a bad cnf value is FATAL" "FATAL LAND-TRAIN: LAND_TRAIN_MAX (or cnf env.land_train.max) must be a positive integer" "$(train SPL_CNF="$T/bad.yaml")"
printf 'env:\n  land_train:\n    max: 7\n    wait_s: 9\n' >"$T/ok.yaml"
has "7. the cnf sets the knobs" "(max 7" "$(WK2="$(lanewt c-117)"; enqueue "$WK2" c-117 "$(commit "$WK2" q.txt q)"; train SPL_CNF="$T/ok.yaml" LAND_TRAIN_NOW=$(( $(date +%s) + 10 )))"

# 8. a live worktree behind a closed folder (what another user's 0700 one looks like)
mkdir "$T/fence"; git -C "$T/train" worktree add -q --detach "$T/fence/live" HEAD
echo staged >"$T/fence/live/s.txt"; git -C "$T/fence/live" add s.txt
WP="$(lanewt c-118)"; P1="$(commit "$WP" p.txt p)"; enqueue "$WP" c-118 "$P1"
chmod 000 "$T/fence"
out="$(train LAND_TRAIN_CMD=run DRY_RUN=0 LAND_TRAIN_NOW=$(( $(date +%s) + 301 )))"
chmod 700 "$T/fence"
has "8. the train lands beside a fenced worktree" "LANDED LAND-TRAIN: " "$out"
got="$(git -C "$T/fence/live" status --porcelain 2>&1)"
[[ "$got" == "A  s.txt" ]] && pass "8. the fenced live worktree keeps its entry and its staged file" || fail "8. the fenced worktree: $got"
[[ "$(git -C "$T/train" worktree list | wc -l)" == 2 ]] && pass "8. the train's own scratch worktree is gone" || fail "8. left: $(git -C "$T/train" worktree list)"

# 9. a run killed between its push and its releases
: >"$T/send.log"
WQ="$(lanewt c-119)"; Q9="$(commit "$WQ" q9.txt q9)"; enqueue "$WQ" c-119 "$Q9"
WR="$(lanewt c-120)"; R9="$(commit "$WR" r9.txt r9)"; enqueue "$WR" c-120 "$R9"
sq="$(git -C "$T/train" ls-remote "$B" 'refs/land-queue/*' | awk -F/ '$3 ~ /^[0-9]+$/ { print $3 }' | sort | tail -n 2 | paste -sd' ')"
cat >"$B/hooks/post-receive" <<EOF
#!/bin/bash
while read -r _ _ r; do [[ "\$r" == refs/heads/master ]] && hit=1; done
[[ -n "\${hit:-}" && -e "$T/kill9" ]] || exit 0
rm -f "$T/kill9"; p=\$PPID
while [[ "\$p" -gt 1 ]]; do
  [[ "\$(ps -o comm= -p "\$p")" == bash ]] && { kill -9 "\$p"; exit 0; }
  p="\$(ps -o ppid= -p "\$p" | tr -d ' ')"
done
EOF
chmod +x "$B/hooks/post-receive"; : >"$T/kill9"
out="$(train LAND_TRAIN_CMD=run DRY_RUN=0 LAND_TRAIN_NOW=$(( $(date +%s) + 301 )))"
rm -f "$B/hooks/post-receive"
M9="$(master)"
on_master "$Q9" && on_master "$R9" && pass "9. setup: the killed run pushed both patches" || { fail "9. setup: the killed run did not push"; printf '%s\n' "$out" | tail -n 8; }
lacks "9. setup: the run died before its releases" "LANDED LAND-TRAIN" "$out"
! released "${sq% *}" && ! released "${sq#* }" && pass "9. setup: neither entry ($sq) is released" || fail "9. setup: an entry was released"
out="$(train LAND_TRAIN_CMD=run DRY_RUN=0 LAND_TRAIN_NOW=$(( $(date +%s) + 301 )) LAND_SLOT_NOW=$(( $(date +%s) + 30000 )) LAND_SLOT_WAIT_MAX_S=5)"
has "9. the next pass reads the killed push as landed" "a killed run pushed ${M9:0:12}, on origin/master: its entries are landed" "$out"
[[ ! -s "$T/send.log" ]] && pass "9. nobody is sent back" || { fail "9. a landed entry was sent back"; cat "$T/send.log"; }
git -C "$T/train" fetch -q --prune origin '+refs/land-queue/*:refs/land-queue/*'
for e in $sq; do
  has "9. entry $e is released as landed" "why: landed-${M9:0:12}" "$(git -C "$T/train" log -1 --format=%B "refs/land-queue/$e-done" 2>&1)"
  has "9. its release names its landed range" "range: $(awk '{ print $2 }' "$SR/c-$([[ "$e" == "${sq% *}" ]] && echo 119 || echo 120)/lifetime/push-master/pushes.log")" "$(git -C "$T/train" log -1 --format=%B "refs/land-queue/$e-done" 2>&1)"
done
[[ "$(grep -c "\.\.$M9\$" "$SR/c-120/lifetime/push-master/pushes.log" 2>/dev/null)" == 1 ]] && pass "9. the last lane's range is recorded once" || fail "9. c-120's pushes.log: $(cat "$SR/c-120/lifetime/push-master/pushes.log" 2>&1)"
[[ "$(grep -c . "$SR/c-119/lifetime/push-master/pushes.log" 2>/dev/null)" == 1 ]] && pass "9. the first lane's range is recorded once" || fail "9. c-119's pushes.log: $(cat "$SR/c-119/lifetime/push-master/pushes.log" 2>&1)"
[[ "$(master)" == "$M9" ]] && pass "9. master is not pushed again" || fail "9. master moved: $(git -C "$T/train" log --oneline "$M9..$(master)" | paste -sd';')"
[[ ! -e "$T/lt/landing" ]] && pass "9. the journal is gone" || fail "9. the journal stays"

# 10. a run killed before its push: its journal's top is not on master
late() { echo "LAND_TRAIN_NOW=$(( $(date +%s) + 301 ))"; }
lastseq() { git -C "$T/train" ls-remote "$B" 'refs/land-queue/*' | awk -F/ '$3 ~ /^[0-9]+$/ { print $3 }' | sort | tail -n 1; }
donemsg() { git -C "$T/train" fetch -q --prune origin '+refs/land-queue/*:refs/land-queue/*'; git -C "$T/train" log -1 --format=%B "refs/land-queue/$1-done" 2>&1; }
: >"$T/send.log"
WS="$(lanewt c-121)"; S1="$(commit "$WS" s1.txt s1)"; enqueue "$WS" c-121 "$S1"; q10="$(lastseq)"
dead="$(git -C "$WS" commit-tree "$S1^{tree}" -p "$S1^" -m "the top the killed run never pushed")"
printf 'top %s\n%s %s %s %s %s %s\n' "$dead" "$q10" "$(SNIPPET="_spl_land_slot_owner c-121@$BX" in_orc 2>/dev/null)" "$S1" "$GO_ID" "$(master)" "$dead" >"$T/lt/landing"
out="$(train LAND_TRAIN_CMD=run DRY_RUN=0 "$(late)")"
has "10. the journal's top is not on master: its entries stay queued" "a killed run's push ${dead:0:12} is not on origin/master: its entries stay queued" "$out"
lacks "10. no release for the push that never landed" "landed-${dead:0:12}" "$(donemsg "$q10")"
on_master "$S1" && pass "10. the entry lands for real" || { fail "10. the change is lost: not on master"; printf '%s\n' "$out" | tail -n 8; }
has "10. it is released for the real land" "why: landed-$(master | cut -c1-12)" "$(donemsg "$q10")"
[[ ! -s "$T/send.log" ]] && pass "10. nobody is sent back" || { fail "10. sent back"; cat "$T/send.log"; }

# 11. a lane of another box
LB="$T/lbspool"
mkdir -p "$LB/dispatch"; printf 'c-003@%s %s\n' "$BX" "$(date +%s)" >"$LB/dispatch/lease"
onlb() { printf 'c-003@%s %s\n' "$BX" "$(date +%s)" >"$LB/dispatch/lease"; in_orc SPOOL_ROOT="$LB" SPOOL_BOX_TAG=lb SPOOL_DESK_BOX=lb TMPDIR="$T/tmp" "$@" 2>&1; }
lbq() {  # <dir> <id> <sha> <go>: the enqueue on lb
  git -C "$1" push -q -f origin "$3:refs/heads/review/$2"
  SNIPPET='cd "$WT" && do_spl_land_queue' onlb WT="$1" LAND_QUEUE_CMD=enqueue LAND_QUEUE_GO="$4" LAND_QUEUE_SHA="$3" AGENT_ID="$2" DRY_RUN=0
}
: >"$T/send.log"
WY="$(lanewt c-150)"; Y1="$(commit "$WY" y1.txt y1)"; go c-150@lb "$Y1"; passrow c-150 "$Y1"
out="$(lbq "$WY" c-150 "$Y1" "$GO_ID")"
has "11. the off-box enqueue is queued, NOT checked" "OK LAND-QUEUE: queued, NOT checked" "$out"
has "11. it is an entry" "as land queue entry" "$out"; q11="$(lastseq)"
WZ="$(lanewt c-151)"; Z1="$(commit "$WZ" z1.txt z1)"
out="$(lbq "$WZ" c-151 "$Z1" "$(uuid 7001)")"
has "11. RED a forged off-box entry (no GO anywhere) is queued the same way" "as land queue entry" "$out"; q11f="$(lastseq)"
out="$(train LAND_TRAIN_CMD=run DRY_RUN=0 "$(late)")"
on_master "$Y1" && pass "11. the off-box lane with its GO lands" || { fail "11. c-150 did not land"; printf '%s\n' "$out" | tail -n 8; }
has "11. its entry is released landed" "why: landed-" "$(donemsg "$q11")"
! on_master "$Z1" && pass "11. the forged entry does not land" || fail "11. a forged entry is on master"
has "11. the train refuses the forged entry" "the land queue check refused it again: (a) no message $(uuid 7001)" "$out"
has "11. the forged entry is released sent-back" "why: sent-back" "$(donemsg "$q11f")"

# 12. a FAIL newer than the PASS
: >"$T/send.log"
W12="$(lanewt c-153)"; P12="$(commit "$W12" p12.txt p12)"; enqueue "$W12" c-153 "$P12"; q12="$(lastseq)"
echo "VERDICT 2026-12-24T08:00:00Z $(uuid 7004) dispatch-t g-526@$BX FAIL $P12 read" >>"$SR/dispatch/verdicts.log"
out="$(train LAND_TRAIN_CMD=run DRY_RUN=0 "$(late)")"
! on_master "$P12" && pass "12. RED the FAILed sha does not land" || fail "12. a FAILed sha is on master"
grep -q -- "--to c-153 --kind reject .*the newest review verdict of ${P12:0:12} is a FAIL (read)" "$T/send.log" && pass "12. the lane is sent back with the FAIL" || { fail "12. not sent back"; cat "$T/send.log"; }
has "12. its entry is released sent-back" "why: sent-back" "$(donemsg "$q12")"

# 13. the dispatch seats swap the lease
: >"$T/send.log"
W13="$(lanewt c-154)"; P13="$(commit "$W13" p13.txt p13)"; enqueue "$W13" c-154 "$P13"
printf 'LEASE_MASTER=c-002\nLEASE_FAILOVER=c-003\n' >"$SR/dispatch/lease.conf"; lease c-002
out="$(train LAND_TRAIN_CMD=run DRY_RUN=0 "$(late)")"
on_master "$P13" && pass "13. a GO of the former holder lands under the new one" || { fail "13. c-154 did not land"; printf '%s\n' "$out" | tail -n 8; }
[[ ! -s "$T/send.log" ]] && pass "13. nobody is sent back for the seat change" || { fail "13. sent back"; cat "$T/send.log"; }
rm -f "$SR/dispatch/lease.conf"; lease c-003

# 14. the lease moved here from another box: the GO is not here
: >"$T/send.log"
W14="$(lanewt c-155)"; P14="$(commit "$W14" p14.txt p14)"; enqueue "$W14" c-155 "$P14"; q14="$(lastseq)"
rm -f "$SR/c-003/outbox/"*"-${GO_ID:0:8}.json"
out="$(train LAND_TRAIN_CMD=run DRY_RUN=0 "$(late)")"
! on_master "$P14" && pass "14. an entry whose GO is not on this box does not land" || fail "14. it landed"
grep -q -- "--to c-155 --kind reject .*a GO sent while the lease was on another box is not here: ask the holder for a GO" "$T/send.log" && pass "14. it is sent back with that reason" || { fail "14. not sent back"; cat "$T/send.log"; }
has "14. its entry is released sent-back" "why: sent-back" "$(donemsg "$q14")"

# 15. a lander
: >"$T/send.log"
W15="$(lanewt c-156)"; P15="$(commit "$W15" p15.txt p15)"; R15="$(uuid 7015)"
echo "PASS 2026-12-24T07:07:08Z $R15 dispatch-w c-202 g-525 $P15" >>"$SR/dispatch/automation.log"
echo "LANDER 2026-12-24T07:07:09Z $R15 dispatch-w c-202 $P15 SPL-1 pid0 c003-spl1-land-${P15:0:8} $(uuid 7016)" >>"$SR/dispatch/automation.log"
git -C "$W15" push -q -f origin "$P15:refs/heads/review/c-156"
out="$(SNIPPET='cd "$WT" && do_spl_land_queue' in_orc WT="$W15" LAND_QUEUE_CMD=enqueue LAND_QUEUE_GO="$R15" AGENT_ID=c-156 DRY_RUN=0 2>&1)"
has "15. setup: the lander's entry is queued" "OK LAND-QUEUE: LANDER of review $R15" "$out"
out="$(train LAND_TRAIN_CMD=run DRY_RUN=0 "$(late)")"
on_master "$P15" && pass "15. the lander's sha lands" || { fail "15. the lander did not land"; printf '%s\n' "$out" | tail -n 8; }
[[ -s "$SR/c-156/lifetime/push-master/pushes.log" ]] && pass "15. the lander's range is recorded" || fail "15. no pushes.log for c-156"

# 16. an off-box lane learns it landed, on its own box
lbpush() { local d="$1"; shift; SNIPPET='do_spl_push_master' onlb PUSH_WORKTREE="$d" FETCH_FRESH_MAX_AGE=0 LAND_TRAIN=1 "$@"; }
lbwt() {  # <id>: a worktree of a fresh clone on master, with the lane's lb spool dirs
  local c; c="$(lanewt "$1")"; mkdir -p "$LB/$1/lifetime" "$LB/$1/inbox"
  git -C "$c" worktree add -q -b "$1-x" "$T/lbwt/$1" origin/master 2>/dev/null; echo "$T/lbwt/$1"
}
lbgo() {  # <id> <sha>: the holder's GO on tb, its copy in the lane's lb inbox
  go "$1@lb" "$2"; passrow "$1" "$2"
  cp "$SR/c-003/outbox/"*"-${GO_ID:0:8}.json" "$LB/$1/inbox/"; sed -i 's/"from":"c-003"/"from":"c-003@tb"/' "$LB/$1/inbox/"*"-${GO_ID:0:8}.json"
}
: >"$T/send.log"
WT="$(lbwt c-160)"; T0="$(commit "$WT" t0.txt t0)"; git -C "$WT" push -q origin "$T0:refs/heads/review/c-160"; lbgo c-160 "$T0"
out="$(lbpush "$WT" AGENT_ID=c-160)"
has "16. setup: the off-box lane's push is queued" "queued as land queue entry" "$out"
q16="$(lastseq)"
WU="$(lanewt c-122)"; U1="$(commit "$WU" u1.txt u1)"; enqueue "$WU" c-122 "$U1"
out="$(lbpush "$WT" AGENT_ID=c-160 PUSH_CMD=status)"; rc=$?
[[ "$rc" == 3 ]] && pass "16. status exits 3 while queued" || fail "16. status rc $rc while queued"
M16="$(master)"
out="$(train LAND_TRAIN_CMD=run DRY_RUN=0)"
has "16. the train lands both" "2 lanes" "$(grep '^LANDED' <<<"$out")"
own="$(git -C "$T/train" rev-parse "$(master)^")"
[[ "$(pid "$own")" == "$(pid "$T0")" ]] || fail "16. setup: c-160's own top is not below the train's top"
has "16. its release names its own range" "range: $M16..$own" "$(donemsg "$q16")"
out="$(lbpush "$WT" AGENT_ID=c-160 PUSH_CMD=status)"; rc=$?
[[ "$rc" == 0 ]] && pass "16. status on the lane's own box exits 0" || { fail "16. status rc $rc"; printf '%s\n' "$out" | tail -n 5; }
has "16. PUSHED <its own top>, not the train's" "PUSHED $own" "$out"
has "16. its own range" "range=$M16..$own" "$out"
lbpush "$WT" AGENT_ID=c-160 PUSH_CMD=status >/dev/null
[[ "$(awk '{ print $2 }' "$LB/c-160/lifetime/push-master/pushes.log" 2>/dev/null)" == "$M16..$own" ]] && pass "16. its pushes.log holds the range once" || fail "16. pushes.log: $(cat "$LB/c-160/lifetime/push-master/pushes.log" 2>&1)"
[[ ! -e "$SR/c-160/lifetime/push-master/pushes.log" ]] && pass "16. nothing is recorded for the same id on the train's box" || fail "16. the train's box recorded c-160"
got="$(SNIPPET="_spl_accepted_close_ranges c-160 $WT" onlb)"
has "16. reader: Rule 2 (do_spl_accepted_close) finds the range" "$M16..$own" "$got"
got="$(SNIPPET="_spl_lane_end_hand $LB c-160" onlb IN_ORC_RUN="$IN_ORC_RUN spl-lane-issue spl-lane-end-post")"
has "16. reader: the lane end post finds the range" "$M16..$own" "$got"
got="$(SNIPPET="source $PROJ_ROOT/src/bash/features/spawn-agents/lib/lane-issue.inc.sh; li_own_cites $LB c-160 $WT SPL-1" onlb)"
has "16. reader: the lane issue's own landed commits (also do_spl_spawn_after) hold it" "$own" "$got"

# 17. an off-box lane and an off-box lander sent back reach their own box
lease c-003
ptrain() {  # as train, each phase write logged
  SNIPPET='spl_lane_phase_set() { echo "PHASE $*" >>"$PLOG"; }; cd "$WT" && do_spl_land_train' in_orc WT="$T/train" PLOG="$T/send.log" LAND_TRAIN_GATE_CMD="bash $T/gate.sh" \
    LAND_TRAIN_SEND_CMD="bash $T/send.sh" LAND_TRAIN_STATE="$T/lt" TMPDIR="$T/tmp" LAND_SLOT_POLL_S=1 LAND_TRAIN_CMD=run DRY_RUN=0 "$(late)" 2>&1
}
: >"$T/send.log"
WK7="$(lanewt c-125)"; K7="$(commit "$WK7" base.txt "$(printf 'one\nTWO-k\nthree')")"; enqueue "$WK7" c-125 "$K7"
WT="$(lbwt c-161)"; X7="$(commit "$WT" base.txt "$(printf 'one\nTWO-x\nthree')")"; git -C "$WT" push -q origin "$X7:refs/heads/review/c-161"; lbgo c-161 "$X7"
has "17. setup: the off-box lane's push is queued" "queued as land queue entry" "$(lbpush "$WT" AGENT_ID=c-161)"
t17="$(jq -r "select(.to == \"c-161@lb\") | .task_id" "$SR/c-003/outbox/"*.json | sed -n 1p)"
out="$(ptrain)"
grep -q -- "--to c-161@lb --kind reject --task $t17 .*CONFLICT, your lane stops" "$T/send.log" && pass "17. RED the off-box lane's reject goes to c-161@lb on its GO's task" ||
  { fail "17. no reject to c-161@lb"; cat "$T/send.log"; printf '%s\n' "$out" | tail -n 5; }
grep -qx "PHASE c-161 build lb" "$T/send.log" && pass "17. its phase row on lb reads build" || fail "17. phase: $(grep PHASE "$T/send.log")"
out="$(lbpush "$WT" AGENT_ID=c-161 PUSH_CMD=status)"; rc=$?
[[ "$rc" == 1 ]] && grep -q REFUSED <<<"$out" && pass "17. its status on lb reads REFUSED" || { fail "17. status rc $rc"; printf '%s\n' "$out" | tail -n 4; }
: >"$T/send.log"
printf 'LEASE_PRIORITY=%s,lb\n' "$BX" >"$SR/dispatch/lease.conf"
WW="$(lbwt c-162)"; W7="$(commit "$WW" w7.txt w7)"; R17="$(uuid 7017)"
echo "PASS 2026-12-24T07:07:08Z $R17 dispatch-w4 c-202 g-525 $W7" >>"$SR/dispatch/automation.log"
echo "LANDER 2026-12-24T07:07:09Z $R17 dispatch-w4 c-202 $W7 SPL-1 pid0 c003-spl1-land-${W7:0:8} $(uuid 7018)" >>"$SR/dispatch/automation.log"
has "17. setup: the off-box lander's entry is queued" "queued as land queue entry" "$(git -C "$WW" push -q origin "$W7:refs/heads/review/c-162"; lbpush "$WW" AGENT_ID=c-162 PUSH_GO="$R17")"
echo "VERDICT 2026-12-24T08:00:00Z $(uuid 7019) dispatch-w4 g-526@$BX FAIL $W7 header" >>"$SR/dispatch/verdicts.log"
out="$(ptrain)"
grep -q -- "--to c-162@lb --kind reject --task dispatch-w4-land .*is a FAIL (header)" "$T/send.log" && pass "17. RED the off-box lander's reject goes to c-162@lb on its own task" ||
  { fail "17. no reject to c-162@lb"; cat "$T/send.log"; printf '%s\n' "$out" | tail -n 5; }
grep -qx "PHASE c-162 build lb" "$T/send.log" && pass "17. the lander's phase row on lb reads build" || fail "17. lander phase: $(grep PHASE "$T/send.log")"
out="$(lbpush "$WW" AGENT_ID=c-162 PUSH_CMD=status)"; rc=$?
[[ "$rc" == 1 ]] && grep -q REFUSED <<<"$out" && pass "17. the lander's status on lb reads REFUSED" || { fail "17. lander status rc $rc"; printf '%s\n' "$out" | tail -n 4; }
! on_master "$W7" && pass "17. the FAILed lander sha did not land" || fail "17. the FAILed sha landed"
rm -f "$SR/dispatch/lease.conf"

# 18. a run killed between its first and its second release
young() { lease c-003; train LAND_TRAIN_CMD=run DRY_RUN=0 LAND_TRAIN_WAIT_S=300 LAND_SLOT_NOW=$(( $(date +%s) + 60000 )) LAND_SLOT_WAIT_MAX_S=5 "$@"; }
unsent() { [[ ! -s "$T/send.log" ]] && pass "$1" || { fail "$1"; cat "$T/send.log"; }; }
two() {  # <id> <id> <file>: two fresh entries, their numbers in e1 e2
  lease c-003; local w; w="$(lanewt "$1")"; enqueue "$w" "$1" "$(commit "$w" "$3-1.txt" "$3-1")"; e1="$(lastseq)"
  w="$(lanewt "$2")"; enqueue "$w" "$2" "$(commit "$w" "$3-2.txt" "$3-2")"; e2="$(lastseq)"
}
: >"$T/send.log"; two c-171 c-172 p18
cat >"$B/hooks/post-receive" <<EOF
#!/bin/bash
while read -r _ _ r; do [[ "\$r" == refs/land-queue/*-done ]] && hit=1; done
[[ -n "\${hit:-}" ]] || exit 0
p=\$PPID
while [[ "\$p" -gt 1 ]]; do
  # the release runs in a pipeline of the train's shell: kill both
  [[ "\$(ps -o comm= -p "\$p")" == bash ]] && { kill -9 "\$(ps -o ppid= -p "\$p" | tr -d ' ')" "\$p"; exit 0; }
  p="\$(ps -o ppid= -p "\$p" | tr -d ' ')"
done
EOF
chmod +x "$B/hooks/post-receive"
out="$(young)"; rm -f "$B/hooks/post-receive"; M18="$(master)"
lacks "18. setup: the run died in its releases" "LANDED LAND-TRAIN" "$out"
released "$e1" && ! released "$e2" && pass "18. setup: $e1 is released, $e2 is not" || fail "18. setup: the releases of $e1 / $e2: $(tail -n 4 <<<"$out")"
w="$(lanewt c-173)"; Y18="$(commit "$w" y18.txt y18)"
mv "$T/lt/landing" "$T/lt/landing.x"
out="$(young)"; has "18. control: one young entry, no journal: no train leaves" "land train: waits, 1 entry" "$out"
mv "$T/lt/landing.x" "$T/lt/landing"
out="$(young)"
released "$e2" && pass "18. RED the next pass releases $e2 at once" || { fail "18. $e2 waits"; printf '%s\n' "$out" | tail -n 6; }
has "18. $e2 is released as landed" "why: landed-${M18:0:12}" "$(donemsg "$e2")"
unsent "18. nobody is sent back"
[[ "$(master)" == "$M18" && ! -e "$T/lt/landing" ]] && pass "18. master did not move, the journal is gone" || fail "18. master $(master), journal $(cat "$T/lt/landing" 2>&1)"
# a journal and one young entry: the replay runs, the young entry still waits
enqueue "$w" c-173 "$Y18"; y18="$(lastseq)"
printf 'top %s\n' "$M18" >"$T/lt/landing"
out="$(young)"; ! released "$y18" && ! on_master "$Y18" && [[ ! -e "$T/lt/landing" ]] && pass "18. a young entry beside a journal waits its time" || { fail "18. the young entry rode early"; printf '%s\n' "$out" | tail -n 6; }
out="$(young "$(late)")"; on_master "$Y18" && pass "18. and lands after it" || fail "18. c-173 did not land"

# 19. a refused release
: >"$T/send.log"; two c-174 c-175 p19
printf '#!/bin/bash\n[[ "$1" != refs/land-queue/%s-done ]]\n' "$e2" >"$B/hooks/update"; chmod +x "$B/hooks/update"
out="$(young)"; M19="$(master)"
has "19. setup: the push landed, a release was refused" "the release of $e2 was refused" "$out"
[[ -s "$T/lt/landing" ]] && pass "19. RED the journal stays" || fail "19. the journal is gone"
out="$(young "$(late)")"
has "19. RED the replay's release is refused too: GAVE-UP" "GAVE-UP LAND-TRAIN: an entry of the landed ${M19:0:12} is not released" "$out"
[[ -s "$T/lt/landing" ]] && pass "19. the journal still stays" || fail "19. the replay dropped the journal"
unsent "19. nobody is sent back"
rm -f "$B/hooks/update"; out="$(young)"
has "19. a later pass releases it as landed" "why: landed-${M19:0:12}" "$(donemsg "$e2")"
[[ "$(master)" == "$M19" && ! -e "$T/lt/landing" ]] && pass "19. master did not move, the journal is gone" || fail "19. master or journal"

# 20. a journal that cannot be read whole
lease c-003
: >"$T/send.log"; w="$(lanewt c-176)"; J20="$(commit "$w" j20.txt j20)"; enqueue "$w" c-176 "$J20"; e1="$(lastseq)"
own20="$(SNIPPET="_spl_land_slot_owner c-176@$BX" in_orc 2>/dev/null)"
stuck() {  # <label> <text>: GAVE-UP with it, the journal kept, nothing moved
  out="$(young "$(late)")"
  has "20. RED $1: said" "$2" "$out"
  [[ -s "$T/lt/landing" && "$(master)" == "$M19" ]] && ! released "$e1" && pass "20. $1: the journal stays, nothing pushed or released" || fail "20. $1: $(tail -n 4 <<<"$out")"
  unsent "20. $1: nobody is sent back"
}
printf 'top %s\n%s %s %s %s %s\n' "$M19" "$e1" "$own20" "$J20" "$GO_ID" "${M19:0:20}" >"$T/lt/landing"
stuck "a cut line of a landed push" "cannot read the line '$e1 $own20'"
if [[ "$(id -u)" != 0 ]]; then
  chmod 000 "$T/lt/landing"; stuck "an unreadable journal" "GAVE-UP LAND-TRAIN: cannot read the journal"; chmod 600 "$T/lt/landing"
fi
printf 'top %s' "${M19:0:20}" >"$T/lt/landing"
out="$(young "$(late)")"; on_master "$J20" && pass "20. a journal cut before its push: the entry lands" || { fail "20. c-176 did not land"; printf '%s\n' "$out" | tail -n 6; }
unsent "20. nobody is sent back for it"

# 21. a verdicts.log that cannot be read whole
lease c-003
: >"$T/send.log"; w="$(lanewt c-177)"; V21="$(commit "$w" v21.txt v21)"; enqueue "$w" c-177 "$V21"; e1="$(lastseq)"
VL="$SR/dispatch/verdicts.log"; cp "$VL" "$T/vl"
held21() {  # <label>
  out="$(young "$(late)")"
  has "21. RED $1: stays queued" "$e1 stays queued: (b) cannot read" "$out"
  ! on_master "$V21" && ! released "$e1" && pass "21. $1: not landed, not released" || fail "21. $1: landed or released"
  unsent "21. $1: not sent back"
}
printf 'VERDICT 2026-12-24T09:00:00Z %s dispatch-t g-526@%s FAIL %s' "$(uuid 7021)" "$BX" "$V21" >>"$VL"; held21 "a half-written FAIL row"
cp "$T/vl" "$VL"
if [[ "$(id -u)" != 0 ]]; then chmod 000 "$VL"; held21 "an unreadable log"; chmod 600 "$VL"; fi
out="$(young "$(late)")"; on_master "$V21" && pass "21. the log whole again: it lands" || { fail "21. c-177 did not land"; printf '%s\n' "$out" | tail -n 6; }

# 22. a push that fails although master moved
lease c-003
: >"$T/send.log"; w="$(lanewt c-178)"; F22="$(commit "$w" f22.txt f22)"; enqueue "$w" c-178 "$F22"; e1="$(lastseq)"
cat >"$B/hooks/post-receive" <<EOF
#!/bin/bash
while read -r _ _ r; do [[ "\$r" == refs/heads/master ]] && hit=1; done
[[ -n "\${hit:-}" ]] || exit 0
p=\$PPID  # receive-pack, below the train's git push
while [[ "\$p" -gt 1 ]]; do
  a="\$(ps -o args= -p "\$p")"; [[ "\$a" == git*" push "* ]] && { kill -9 "\$p"; exit 0; }
  p="\$(ps -o ppid= -p "\$p" | tr -d ' ')"
done
EOF
chmod +x "$B/hooks/post-receive"; out="$(young "$(late)")"; rm -f "$B/hooks/post-receive"; M22="$(master)"
on_master "$F22" && ! released "$e1" && grep -q "the push of .* was refused" <<<"$out" && pass "22. setup: the push landed and failed" || { fail "22. setup"; printf '%s\n' "$out" | tail -n 6; }
out="$(young "$(late)")"
has "22. RED the next pass releases it as landed" "why: landed-${M22:0:12}" "$(donemsg "$e1")"
unsent "22. nobody is sent back"
[[ "$(master)" == "$M22" ]] && pass "22. master is not pushed again" || fail "22. master moved"

echo "spl-land-train: $fails failure(s)"
[[ "$fails" == 0 ]]
