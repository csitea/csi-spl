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
#  10. RED (review r1 T1): a run killed BEFORE its push left a journal whose
#      top is not on master -> no entry is released for it, the entry stays
#      queued, lands for real in that pass, nobody is sent back
#  11. RED (review r1 T2), two spool roots: a lane of another box (lb) pushes
#      its GO'd sha (LAND_TRAIN=1), the train here (tb) lands it -> the lane's
#      PUSH_CMD=status on lb exits 0 with `PUSHED <its own top>` and its own
#      range=, from its entry's release; the range is in its pushes.log once,
#      where the other readers find it (Rule 2's ranges, the lane end post,
#      the lane issue's landed check)
#  12. a forged off-box entry (asks the lane wrote itself pass the check on
#      its box) is sent back by the train, and nothing lands
#  13. RED (review r1 W4): an off-box lander sent back (a conflict; a FAIL
#      newer than its PASS) gets the reject as <id>@<its box> on its own task,
#      and its phase row on that box reads build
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

# 11. an off-box lane, end to end: its own spool root and box
LB="$T/lbspool"
mkdir -p "$LB/dispatch" "$T/hub"; printf 'c-003@%s %s\n' "$BX" "$(date +%s)" >"$LB/dispatch/lease"
printf '#!/bin/bash\ncat "%s/hub/$1.json"\n' "$T" >"$T/hubrow"; chmod +x "$T/hubrow"
echo '[]' >"$T/asks.json"
ASKS=(LAND_QUEUE_ASKS_CMD="cat $T/asks.json")
onlb() { in_orc SPOOL_ROOT="$LB" SPOOL_BOX_TAG=lb SPOOL_DESK_BOX=lb LAND_QUEUE_HUB_CMD="$T/hubrow" "${ASKS[@]}" TMPDIR="$T/tmp" "$@" 2>&1; }
lbpush() { local d="$1"; shift; SNIPPET='do_spl_push_master' onlb PUSH_WORKTREE="$d" FETCH_FRESH_MAX_AGE=0 LAND_TRAIN=1 "$@"; }
: >"$T/send.log"
# another lane's change in the same train, above it: the train's top is not c-150's
LM="$(lanewt c-150)"; WT="$T/lbwt/c-150"; mkdir -p "$LB/c-150/lifetime" "$LB/c-150/inbox"
git -C "$LM" worktree add -q -b c-150-x "$WT" origin/master 2>/dev/null
T0="$(commit "$WT" t0.txt t0)"; git -C "$WT" push -q origin "$T0:refs/heads/review/c-150"
go c-150@lb "$T0"; passrow c-150 "$T0"
cp "$SR/c-003/outbox/"*"-${GO_ID:0:8}.json" "$LB/c-150/inbox/"; sed -i 's/"from":"c-003"/"from":"c-003@tb"/' "$LB/c-150/inbox/"*.json
printf '{"msg_id":"%s","from_box":"%s","from_id":"c-003","to_box":"lb","to_id":"c-150","copied_from":null,"body_sha256_16":"%s"}\n' \
  "$GO_ID" "$BX" "$(printf 'from_agent: c-003@%s\nGO %s' "$BX" "$T0" | sha256sum | cut -c1-16)" >"$T/hub/$GO_ID.json"
out="$(lbpush "$WT" AGENT_ID=c-150)"
has "11. setup: the off-box lane's push is queued" "queued as land queue entry" "$out"
WU="$(lanewt c-122)"; U1="$(commit "$WU" u1.txt u1)"; enqueue "$WU" c-122 "$U1"
out="$(lbpush "$WT" AGENT_ID=c-150 PUSH_CMD=status)"; rc=$?
[[ "$rc" == 3 ]] && pass "11. status exits 3 while queued" || fail "11. status rc $rc while queued"
M11="$(master)"
out="$(train LAND_TRAIN_CMD=run DRY_RUN=0 "${ASKS[@]}")"
has "11. the train lands both" "2 lanes" "$(grep '^LANDED' <<<"$out")"
own="$(git -C "$T/train" rev-parse "$(master)^")"
[[ "$(pid "$own")" == "$(pid "$T0")" ]] || fail "11. setup: c-150's own top is not below the train's top"
out="$(lbpush "$WT" AGENT_ID=c-150 PUSH_CMD=status)"; rc=$?
[[ "$rc" == 0 ]] && pass "11. status on the lane's own box exits 0" || { fail "11. status rc $rc"; printf '%s\n' "$out" | tail -n 5; }
has "11. PUSHED <its own top>, not the train's" "PUSHED $own" "$out"
has "11. its own range" "range=$M11..$own" "$out"
lbpush "$WT" AGENT_ID=c-150 PUSH_CMD=status >/dev/null
[[ "$(awk '{ print $2 }' "$LB/c-150/lifetime/push-master/pushes.log" 2>/dev/null)" == "$M11..$own" ]] && pass "11. its pushes.log holds the range once" || fail "11. pushes.log: $(cat "$LB/c-150/lifetime/push-master/pushes.log" 2>&1)"
[[ ! -e "$SR/c-150/lifetime/push-master/pushes.log" ]] && pass "11. nothing is recorded for the same id on the train's box" || fail "11. the train's box recorded c-150"
got="$(SNIPPET="_spl_accepted_close_ranges c-150 $WT" onlb)"
has "11. reader: Rule 2 (do_spl_accepted_close) finds the range" "$M11..$own" "$got"
got="$(SNIPPET="_spl_lane_end_hand $LB c-150" onlb IN_ORC_RUN="$IN_ORC_RUN spl-lane-issue spl-lane-end-post")"
has "11. reader: the lane end post finds the range" "$M11..$own" "$got"
got="$(SNIPPET="source $PROJ_ROOT/src/bash/features/spawn-agents/lib/lane-issue.inc.sh; li_own_cites $LB c-150 $WT SPL-1" onlb)"
has "11. reader: the lane issue's own landed commits (also do_spl_spawn_after) hold it" "$own" "$got"

# 12. a forged off-box entry
lbask() {  # <lander> <sha> <closed by>: the hub's lander ask
  jq -nc --arg a "$(python3 -c 'import sys, uuid; print(uuid.uuid5(uuid.NAMESPACE_URL, "spl-review-go-lander:" + sys.argv[1]))' "$2")" --arg w "placed: $1@lb" \
    --arg p "claude:c003-spl1-land-${2:0:8}" --arg f "c-003@$BX" --arg c "$3" \
    '[{ask_id: $a, src: "hub", state: "done", reason: $w, placement: $p, from: $f, writer_box: "lb", closed_by: $c}]' >"$T/asks.json"
}
lbland() {  # <dir> <lander> <sha> <review msg>: the enqueue on lb
  git -C "$1" push -q -f origin "$3:refs/heads/review/$2"
  SNIPPET='cd "$WT" && do_spl_land_queue' onlb WT="$1" LAND_QUEUE_CMD=enqueue LAND_QUEUE_GO="$4" LAND_QUEUE_SHA="$3" AGENT_ID="$2" DRY_RUN=0
}
ptrain() {  # as train, each phase write logged
  SNIPPET='spl_lane_phase_set() { echo "PHASE $*" >>"$PLOG"; }; cd "$WT" && do_spl_land_train' in_orc WT="$T/train" PLOG="$T/send.log" LAND_TRAIN_GATE_CMD="bash $T/gate.sh" \
    LAND_TRAIN_SEND_CMD="bash $T/send.sh" LAND_TRAIN_STATE="$T/lt" TMPDIR="$T/tmp" LAND_SLOT_POLL_S=1 LAND_TRAIN_CMD=run DRY_RUN=0 "$(late)" "${ASKS[@]}" 2>&1
}
: >"$T/send.log"
WV="$(lanewt c-151)"; V1="$(commit "$WV" v1.txt v1)"; lbask c-151 "$V1" c-001@lb
out="$(lbland "$WV" c-151 "$V1" "$(uuid 7001)")"
has "12. setup: the forged entry passes the check on its own box" "as land queue entry" "$out"
q12="$(lastseq)"; M12="$(master)"
out="$(ptrain)"
[[ "$(master)" == "$M12" ]] && ! on_master "$V1" && pass "12. the forged entry does not land" || fail "12. a forged entry is on master"
grep -q -- '--to c-151@lb --kind reject .*the land queue check refused it again: (a) no message' "$T/send.log" && pass "12. the train sends it back" || { fail "12. not sent back"; cat "$T/send.log"; printf '%s\n' "$out" | tail -n 5; }
has "12. its entry is released sent-back" "why: sent-back" "$(donemsg "$q12")"

# 13. an off-box lander the train sends back
lander() {  # <review msg> <author> <sha>: review-go's PASS and LANDER rows
  echo "PASS 2026-12-24T07:07:08Z $1 dispatch-w4 $2 g-525 $3" >>"$SR/dispatch/automation.log"
  echo "LANDER 2026-12-24T07:07:09Z $1 dispatch-w4 $2 $3 SPL-1 pid0 c003-spl1-land-${3:0:8} $(jq -r '.[0].ask_id' "$T/asks.json")" >>"$SR/dispatch/automation.log"
}
sentback() {  # <label> <reason>
  grep -q -- "--to c-152@lb --kind reject --task dispatch-w4-land .*$2" "$T/send.log" && pass "$1: the reject goes to the lander on its box, on its task" ||
    { fail "$1: no reject to c-152@lb"; cat "$T/send.log"; printf '%s\n' "$out" | tail -n 5; }
  grep -qx "PHASE c-152 build lb" "$T/send.log" && pass "$1: its phase row on its box reads build" || fail "$1: phase: $(grep PHASE "$T/send.log")"
}
: >"$T/send.log"
WW="$(lanewt c-152)"; git -C "$WW" checkout -q --detach "$(git -C "$WW" rev-list --max-parents=0 HEAD)"
W1="$(commit "$WW" base.txt "$(printf 'one\nTWO-w\nthree')")"; lbask c-152 "$W1" c-001@lb; lander "$(uuid 7002)" c-202 "$W1"
has "13. setup: the lander's entry is queued" "as land queue entry" "$(lbland "$WW" c-152 "$W1" "$(uuid 7002)")"
out="$(ptrain)"
sentback "13. a conflict" "CONFLICT, your lane stops"
: >"$T/send.log"
git -C "$WW" checkout -q --detach origin/master
W2="$(commit "$WW" w2.txt w2)"; lbask c-152 "$W2" c-001@lb; lander "$(uuid 7003)" c-202 "$W2"
has "13. setup: the second entry is queued" "as land queue entry" "$(lbland "$WW" c-152 "$W2" "$(uuid 7003)")"
echo "2026-12-24T08:00:00Z review-go $(uuid 7004) action=refused rc=1 task=dispatch-w4 holder=c-003 note_rc=0 why=REVIEW FAIL from g-526@$BX for ${W2:0:12}" >>"$SR/dispatch/automation.log"
out="$(ptrain)"
sentback "13. a FAIL newer than its PASS" "is a FAIL for ${W2:0:12}, newer than its PASS row"
on_master "$W2" && fail "13. the FAILed sha landed" || pass "13. the FAILed sha did not land"

echo "spl-land-train: $fails failure(s)"
[[ "$fails" == 0 ]]
