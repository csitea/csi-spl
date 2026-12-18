#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_push_master and the land train (spec 206 F3 row R11,
# SPL-8286), on a temp bare origin, a fake spool (the lease, the holder's
# outbox, dispatch/automation.log, the lane's inbox / archive and lifetime
# dir), lane worktrees on a branch <id>-x, no hooks, the real land queue
# (R09) and the real train (R10) with a stub gate and a stub send-back.
#   1. RED of the row: a GO'd master push with LAND_TRAIN=1 must not push
#      itself: start enqueues HEAD (the GO found in the lane's archive) ->
#      `QUEUED <sha>`, master unchanged, no worker ran; status exit 3 and
#      `1 of 1 in line`; a second start is `queued already`, one entry
#   2. the train lands it: status exit 0, `PUSHED <top>` with the top on
#      origin's master and `by=land-train entry 000001`; the status file
#      now starts with PUSHED (the readers of the first line see a land)
#   3. LAND_TRAIN 1 but no GO for HEAD -> it pushes itself (PUSHED, today's
#      worker); LAND_TRAIN=0 with a GO -> it pushes itself (the undo); a
#      review/* branch with a GO -> pushed to that branch, not queued
#   4. the setting: cnf env.land_train.enqueue 1 on origin/master enqueues
#      with LAND_TRAIN unset; no key reads nothing (off); PUSH_GO names the GO
#   5. a refused enqueue (a GO with no PASS row, an owner-go hold) -> REFUSED,
#      status exit 1, nothing queued, master unchanged: never a self-push
#   6. a sent-back entry (released by hand, why: hand) -> status REFUSED,
#      exit 1, `ask for a delta GO`
#   7. R7 W1: one lane queues A, then B on top with its own GO; the gate is
#      red on B; the train lands A, sends B back -> B's status is REFUSED,
#      exit 1 (its own <seq>-done, not A's pushes.log line), B not on master
#   8. R7 W2: GO, master moves, the lane rebases (the seed's step) -> start
#      enqueues the GO'd sha (the same patch), never pushes itself
#   9. R7 r2 W1: two lanes in one train -> each status is PUSHED <its own
#      top> with its own range=, not the train's top (the first lane's top is
#      below master); a lane with two entries in one train: the first entry
#      reads its own range, not the second's
#  10. R7 r2 W2: the train landed the entry but the status call cannot fetch
#      master (origin/master.lock held) -> still QUEUED, exit 3, never
#      REFUSED; with the fetch back -> PUSHED
#  11. R7 r2 N1 + N2 (SPL-8354): a whitespace-only change after the GO is
#      another patch: no GO'd sha rides on it, and the head is REFUSED, it
#      needs a delta GO: not queued, not pushed
#  12. SPL-8354 (a): the GO'd head rebased next to a line master changed
#      (another patch, git patch-id --verbatim) -> REFUSED, needs a delta GO,
#      master unchanged, nothing queued; case 8 is its control (a clean
#      replay, the same patch: the GO'd sha is queued)
#  13. SPL-8354 (b): a new commit on a GO'd head -> REFUSED, needs a delta GO
#  14. SPL-8354 control: a GO'd sha the train landed (rebased: another sha)
#      blocks nothing: the lane's next commit with no GO pushes itself
#   RED CONTROL: SPL_PUSH_MASTER_TRAIN_LIB=<spl-push-master.func.sh before
#   SPL-8286> -> every case FAILs (1: the GO'd push lands itself, its worker
#   runs, nothing is queued; the later cases cascade). The one before SPL-8354
#   (origin/master d8f9783bd8) -> 11, 12 and 13 FAIL: each changed GO'd head
#   pushes itself.
#------------------------------------------------------------------------------
# test-timeout: 300
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
unset AGENT_ID PUSH_REMOTE PUSH_BRANCH PUSH_RETRIES PUSH_CMD PUSH_WORKTREE PUSH_STATE_DIR PUSH_GO \
  PUSH_GIT_NAME PUSH_GIT_EMAIL PUSH_FETCH_SCRIPT LAND_SLOT LAND_CONCURRENCY PUSH_LAND_CONC LAND_TRAIN \
  LAND_QUEUE_CMD LAND_QUEUE_GO LAND_QUEUE_SHA LAND_QUEUE_LANE LAND_QUEUE_SEQ LAND_QUEUE_REMOTE \
  LAND_TRAIN_CMD LAND_TRAIN_MAX LAND_TRAIN_WAIT_S LAND_TRAIN_RETRIES LAND_TRAIN_REMOTE LAND_TRAIN_STATE \
  LAND_TRAIN_GATE_CMD LAND_TRAIN_SEND_CMD LAND_TRAIN_NOW LEASE_MACHINE LEASE_STALE SPL_PREPUSH_OVERRIDE SPL_CNF
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_QUARANTINE_PATH GIT_COMMON_DIR GIT_PREFIX 2>/dev/null || true
export IN_ORC_RUN="spl-push-master spl-land-slot spl-land-queue spl-dispatch-lease spl-land-train spl-accepted-close spl-done-claim-check"
if [ -n "${SPL_PUSH_MASTER_TRAIN_LIB:-}" ]; then
  # the red control: the push worker under test is that copy, in place of the tree's
  mkdir -p "$T/orc/src/bash"; cp -r "$PROJ_ROOT/lib" "$T/orc/"; cp -r "$PROJ_ROOT/src/bash/run" "$PROJ_ROOT/src/bash/features" "$T/orc/src/bash/"
  cp "$SPL_PUSH_MASTER_TRAIN_LIB" "$T/orc/src/bash/run/spl-push-master.func.sh"
  PROJ_ROOT="$T/orc"
fi
SR="$T/spool" BX=tb
export SPOOL_ROOT="$SR" SPOOL_BOX_TAG="$BX"
mkdir -p "$SR/dispatch" "$SR/c-003/outbox" "$T/tmp" "$T/nohooks"
: >"$SR/dispatch/automation.log"
printf '%s %s\n' c-003 "$(date +%s)" >"$SR/dispatch/lease"

B="$T/origin.git"
EM=lane@example.com
G=(-c user.name=lane -c "user.email=$EM" -c init.defaultBranch=master -c advice.detachedHead=false)
CNF=csi-spl-cnf/csi-spl/all.env.yaml
git "${G[@]}" init -q --bare "$B"
git "${G[@]}" clone -q "$B" "$T/main" 2>/dev/null
git -C "$T/main" config core.hooksPath "$T/nohooks"; git -C "$T/main" config user.name lane; git -C "$T/main" config user.email "$EM"
mkdir -p "$T/main/${CNF%/*}"
printf 'env:\n  land_train:\n    max: 4\n' >"$T/main/$CNF"
git -C "$T/main" add "$CNF" && git -C "$T/main" commit -qm base && git -C "$T/main" push -q origin HEAD:master

printf '#!/bin/bash\nt="$(git -C "$1" rev-parse HEAD^{tree})"\ngit -C "$1" cat-file -e HEAD:bad.txt 2>/dev/null && { echo "GATE $t FAIL" >>"%s/gate.log"; exit 1; }\necho "GATE $t PASS" >>"%s/gate.log"\n' "$T" "$T" >"$T/gate.sh"
printf '#!/bin/bash\necho "SEND $*" >>"%s/send.log"\n' "$T" >"$T/send.sh"

uuid() { printf '%08x-0000-4000-8000-%012x\n' "$1" "$1"; }
N=0
# go <lane> <sha> [nopass]: the holder's GO in its outbox and the lane's
# archive, and the PASS row review-go writes after it; its id in GO_ID
go() {
  local id m; N=$((N + 1)); id="$(uuid "$N")"; GO_ID="$id"
  m="$(printf '{"body":"GO %s","files":[],"from":"c-003","kind":"task","msg_id":"%s","task_id":"dispatch-t%s","to":"%s","ts":"2026-12-17T07:07:%02dZ","v":1}' "$2" "$id" "$N" "$1" "$N")"
  printf '%s' "$m" >"$SR/c-003/outbox/20261217T070706Z--c-003--go-${id:0:8}.json"
  mkdir -p "$SR/$1/archive"; printf '%s' "$m" >"$SR/$1/archive/20261217T070706Z--c-003--go-${id:0:8}.json"
  [[ -n "${3:-}" ]] || echo "PASS 2026-12-17T07:07:08Z $(uuid 9$N) dispatch-t$N $1 g-525 $2" >>"$SR/dispatch/automation.log"
}
# lanewt <id>: a linked worktree of the main clone on branch <id>-x at origin/master
lanewt() {
  local d="$T/wt/$1"
  git -C "$T/main" fetch -q origin
  git -C "$T/main" worktree add -q -b "$1-x" "$d" origin/master 2>/dev/null
  mkdir -p "$SR/$1/lifetime"
  echo "$d"
}
commit() { printf '%s\n' "$3" >"$1/$2"; git -C "$1" add "$2"; git -C "$1" commit -qm "feat(x, SPL-1): $2"; git -C "$1" rev-parse HEAD; }
run() {  # <id> [VAR=value]...
  local l="$1"; shift
  SNIPPET='do_spl_push_master' in_orc PUSH_WORKTREE="$T/wt/$l" FETCH_FRESH_MAX_AGE=0 AGENT_ID="$l" TMPDIR="$T/tmp" "$@" 2>&1
}
st() { run "$1" PUSH_CMD=status >/dev/null; [ "$?" -ne 3 ]; }
verdict() { wait_event 90 st "$1"; run "$1" PUSH_CMD=status; }
train() {
  SNIPPET='cd "$WT" && do_spl_land_train' in_orc WT="$T/main" LAND_TRAIN_GATE_CMD="bash $T/gate.sh" LAND_TRAIN_SEND_CMD="bash $T/send.sh" \
    LAND_TRAIN_STATE="$T/lt" TMPDIR="$T/tmp" LAND_SLOT_POLL_S=1 LAND_TRAIN_CMD=run DRY_RUN=0 LAND_TRAIN_NOW=$(( $(date +%s) + 301 )) 2>&1
}
has() { grep -qF -- "$2" <<<"$3" && pass "$1" || { fail "$1"; printf '%s\n' "$3" | sed 's/^/    | /' | tail -n 15; }; }
master() { git --git-dir="$B" rev-parse master; }
on_master() { git --git-dir="$B" merge-base --is-ancestor "$1" master 2>/dev/null; }
pid() { git -C "$T/main" show "$1" | git patch-id --stable | cut -d" " -f1; }
on_master_patch() { git -C "$T/main" fetch -q origin; [[ -n "$(pid "$1")" && "$(pid "$1")" == "$(pid origin/master)" ]]; }
queued() { git --git-dir="$B" for-each-ref --format='%(refname)' refs/land-queue/ | grep -cE '/[0-9]{6}$'; }
first() { sed -n 1p "$SR/$1/lifetime/push-master/status" 2>/dev/null; }

# 1. RED of the row: a GO'd master push with LAND_TRAIN=1 enqueues, never pushes itself
W="$(lanewt c-101)"; A="$(commit "$W" a.txt a)"; go c-101 "$A"
M0="$(master)"
out="$(run c-101 LAND_TRAIN=1)"; rc=$?
has "1. start enqueues the GO'd head" "queued as land queue entry 000001" "$out"
[[ "$rc" == 0 && "$(master)" == "$M0" ]] && ! on_master "$A" && pass "1. master unchanged: the GO'd push did not push itself" || fail "1. rc $rc, master moved or A on master"
[[ "$(first c-101)" == "QUEUED $A" ]] && pass "1. the status file says QUEUED <sha>" || fail "1. status first line: $(first c-101)"
grep -q "try 1/" "$SR/c-101/lifetime/push-master/log" 2>/dev/null && fail "1. a push worker ran" || pass "1. no push worker ran"
notrunning() { [[ "$(first c-101)" != RUNNING ]]; }
wait_event 60 notrunning
[[ "$(master)" == "$M0" ]] && ! on_master "$A" && pass "1. after any worker would have ended, master is still unchanged" || fail "1. the GO'd head was pushed by the lane itself"
out="$(run c-101 PUSH_CMD=status)"; rc=$?
[[ "$rc" == 3 ]] && pass "1. status exit 3 while queued" || fail "1. status exit $rc"
has "1. status reads the queue" "land queue: entry 000001 queued, 1 of 1 in line" "$out"
out="$(run c-101 LAND_TRAIN=1)"
has "1. a second start finds it queued" "queued as land queue entry 000001" "$out"
[[ "$(queued)" == 1 ]] && pass "1. still one entry" || fail "1. entries: $(queued)"

# 2. the train lands it; status reads it as PUSHED <top>
out="$(train)"
has "2. the train lands the entry" "LANDED LAND-TRAIN: " "$out"
out="$(run c-101 PUSH_CMD=status)"; rc=$?
top="$(sed -n '1s/^PUSHED //p' <<<"$out")"
[[ "$rc" == 0 && "$top" == "$(master)" ]] && pass "2. status exit 0, PUSHED <master's new top>" || { fail "2. rc $rc, top '$top'"; printf '%s\n' "$out" | sed 's/^/    | /'; }
has "2. it names the train entry" "by=land-train entry 000001" "$out"
on_master_patch "$A" && pass "2. the GO'd patch is master's top" || fail "2. A's patch is not on master"
[[ "$(first c-101)" == "PUSHED $top" ]] && pass "2. the status file now starts with PUSHED" || fail "2. status first line: $(first c-101)"

# 3. no GO for HEAD, LAND_TRAIN=0, a review/ branch: today's push
W="$(lanewt c-102)"; C="$(commit "$W" c.txt c)"
out="$(run c-102 LAND_TRAIN=1)"
has "3. no GO for HEAD: it says so" "no GO ${C:0:12} for c-102: it pushes itself" "$out"
out="$(verdict c-102)"
has "3. no GO for HEAD: PUSHED by its own worker" "PUSHED $C" "$out"
W="$(lanewt c-103)"; D="$(commit "$W" d.txt d)"; go c-103 "$D"
out="$(run c-103 LAND_TRAIN=0)"; out="$(verdict c-103)"
has "3. LAND_TRAIN=0 with a GO: it pushes itself (the undo)" "PUSHED $D" "$out"
W="$(lanewt c-104)"; E="$(commit "$W" e.txt e)"; go c-104 "$E"
out="$(run c-104 LAND_TRAIN=1 PUSH_BRANCH=review/c-104)"; out="$(verdict c-104)"
has "3. a review/ branch with a GO: pushed there" "PUSHED $E" "$out"
git --git-dir="$B" merge-base --is-ancestor "$E" review/c-104 2>/dev/null && ! on_master "$E" && [[ "$(queued)" == 1 ]] &&
  pass "3. on review/c-104, not on master, not queued" || fail "3. the review push went elsewhere"

# 4. the setting
git -C "$T/main" fetch -q origin && git -C "$T/main" checkout -q --detach origin/master
v="$(SNIPPET='cd "$WT" && _spl_push_master_cnf origin land_train enqueue' in_orc WT="$T/main" 2>&1)"
[[ -z "$v" ]] && pass "4. no enqueue key on master reads nothing (off)" || fail "4. read '$v'"
printf 'env:\n  land_train:\n    max: 4\n    enqueue: 1 # the train\n' >"$T/main/$CNF"
git -C "$T/main" add "$CNF" && git -C "$T/main" commit -qm "cnf: enqueue" && git -C "$T/main" push -q origin HEAD:master
W="$(lanewt c-105)"; F="$(commit "$W" f.txt f)"; go c-105 "$F" ; GF="$GO_ID"
rm -f "$SR/c-105/archive/"*.json
out="$(run c-105)"
has "4. cnf enqueue 1, no GO in the archive: it pushes itself" "no GO ${F:0:12} for c-105" "$out"
verdict c-105 >/dev/null
W="$(lanewt c-106)"; H="$(commit "$W" h.txt h)"; go c-106 "$H"; GH="$GO_ID"
rm -f "$SR/c-106/archive/"*.json
out="$(run c-106 PUSH_GO="$GH")"
has "4. cnf enqueue 1 + PUSH_GO: queued" "queued as land queue entry 000002" "$out"
on_master "$H" && fail "4. H was pushed" || pass "4. H not pushed by the lane"
: "$GF"

# 5. a refused enqueue never pushes
W="$(lanewt c-107)"; K="$(commit "$W" k.txt k)"; go c-107 "$K" nopass
M1="$(master)"
out="$(run c-107 LAND_TRAIN=1)"; rc=$?
has "5. the queue's refusal is reported" "REFUSED the land queue refused ${K:0:12}" "$out"
has "5. its reason: no PASS row" "(b) automation.log has no PASS row" "$out"
[[ "$rc" == 1 && "$(master)" == "$M1" && "$(queued)" == 2 ]] && pass "5. exit 1, master unchanged, nothing queued" || fail "5. rc $rc, entries $(queued)"
out="$(run c-107 PUSH_CMD=status)"; rc=$?
[[ "$rc" == 1 ]] && pass "5. status exit 1" || fail "5. status exit $rc"

# 6. a sent-back entry (released with no land)
out="$(SNIPPET='cd "$WT" && do_spl_land_queue' in_orc WT="$T/main" LAND_QUEUE_CMD=release LAND_QUEUE_SEQ=000002 DRY_RUN=0 2>&1)"
has "6. setup: entry 000002 released by hand" "OK released land queue entry 000002" "$out"
out="$(run c-106 PUSH_CMD=status)"; rc=$?
[[ "$rc" == 1 ]] && pass "6. status exit 1" || fail "6. status exit $rc"
has "6. it says the train sent it back" "released (hand), not landed" "$out"
has "6. and what to do" "ask for a delta GO" "$out"

# 7. R7 W1: a sent-back entry never reads PUSHED from another entry's land
W="$(lanewt c-110)"; A7="$(commit "$W" a7.txt a7)"; go c-110 "$A7"
out="$(run c-110 LAND_TRAIN=1)"
has "7. setup: A queued" "queued as land queue entry 000003" "$out"
B7="$(commit "$W" bad.txt b7)"; go c-110 "$B7"
out="$(run c-110 LAND_TRAIN=1)"
has "7. setup: B queued on top of A" "queued as land queue entry 000004" "$out"
out="$(train)"
has "7. setup: the train lands one lane" "LANDED LAND-TRAIN: " "$out"
git --git-dir="$B" log --format=%s master | grep 'a7.txt' >/dev/null && pass "7. A landed" || fail "7. A not on master"
out="$(run c-110 PUSH_CMD=status)"; rc=$?
[[ "$rc" == 1 ]] && pass "7. B's status exit 1" || { fail "7. B's status exit $rc"; printf '%s\n' "$out" | sed 's/^/    | /'; }
has "7. B reads its own release: sent back" "released (sent-back), not landed" "$out"
git --git-dir="$B" log --format=%s master | grep 'bad.txt' >/dev/null && fail "7. B is on master" || pass "7. B is not on master"

# 8. R7 W2: the GO'd head rebased onto a moved master is still the train's
W="$(lanewt c-111)"; P8="$(commit "$W" p8.txt p8)"; go c-111 "$P8"
git -C "$T/main" fetch -q origin && git -C "$T/main" checkout -q --detach origin/master
printf 'q\n' >"$T/main/q8.txt"; git -C "$T/main" add q8.txt && git -C "$T/main" commit -qm "feat(x, SPL-1): q8.txt" && git -C "$T/main" push -q origin HEAD:master
git -C "$W" fetch -q origin && git -C "$W" rebase -q origin/master
P8R="$(git -C "$W" rev-parse HEAD)"
[[ "$P8R" != "$P8" ]] && pass "8. setup: the rebase gave HEAD a new sha" || fail "8. setup: HEAD unchanged"
M8="$(master)"
out="$(run c-111 LAND_TRAIN=1)"; rc=$?
has "8. it finds the GO'd sha by its patch" "the GO'd ${P8:0:12} is queued, not HEAD" "$out"
has "8. and queues it" "queued as land queue entry 000005" "$out"
[[ "$rc" == 0 && "$(master)" == "$M8" ]] && pass "8. exit 0, master unchanged: no self-push" || fail "8. rc $rc, master moved"
[[ "$(first c-111)" == "QUEUED $P8" ]] && pass "8. the status file says QUEUED <the GO'd sha>" || fail "8. status first line: $(first c-111)"

# own <id> <status out>: the top of the range= line, checked to be its PUSHED sha
rtop() { sed -n 's/^range=[0-9a-f]\{40\}[.][.]//p' <<<"$1"; }
subj() { git --git-dir="$B" log -1 --format=%s "$1" 2>/dev/null; }

# 9. R7 r2 W1: every lane of a train reads its own top and range
WA="$(lanewt c-112)"; A9="$(commit "$WA" a9.txt a9)"; go c-112 "$A9"
WB="$(lanewt c-113)"; B9="$(commit "$WB" b9.txt b9)"; go c-113 "$B9"
out="$(run c-112 LAND_TRAIN=1)"; has "9. setup: lane A queued" "queued as land queue entry 000006" "$out"
out="$(run c-113 LAND_TRAIN=1)"; has "9. setup: lane B queued" "queued as land queue entry 000007" "$out"
out="$(train)"
has "9. setup: one train lands both lanes" "LANDED LAND-TRAIN: " "$out"
has "9. setup: both entries in it" "000006 000007" "$out"
M9="$(master)"
outA="$(run c-112 PUSH_CMD=status)"; rcA=$?
outB="$(run c-113 PUSH_CMD=status)"; rcB=$?
tA="$(sed -n '1s/^PUSHED //p' <<<"$outA")"; tB="$(sed -n '1s/^PUSHED //p' <<<"$outB")"
[[ "$rcA" == 0 && "$rcB" == 0 ]] && pass "9. both statuses exit 0" || fail "9. exits A $rcA B $rcB"
[[ "$tA" =~ ^[0-9a-f]{40}$ && "$tA" != "$M9" ]] && on_master "$tA" && [[ "$(subj "$tA")" == *a9.txt ]] &&
  pass "9. lane A reads PUSHED <its own top>, below the train's top" || { fail "9. lane A top '$tA' (train $M9)"; printf '%s\n' "$outA" | sed 's/^/    | /'; }
[[ "$(rtop "$outA")" == "$tA" ]] && pass "9. lane A's range= ends at its own top" || fail "9. lane A range: $(grep range= <<<"$outA")"
[[ "$tB" == "$M9" && "$(subj "$tB")" == *b9.txt && "$(rtop "$outB")" == "$tB" ]] &&
  pass "9. lane B reads PUSHED <its own top> = the train's, with its range" || { fail "9. lane B top '$tB'"; printf '%s\n' "$outB" | sed 's/^/    | /'; }
has "9. lane A names the train's top apart" "train=$M9" "$outA"
grep -qs "PUSHED $tA" "$SR/c-112/lifetime/push-master/status" && pass "9. the retest reader finds 'PUSHED <own sha>' in A's status" || fail "9. no PUSHED $tA in A's status file"

W="$(lanewt c-114)"; X9="$(commit "$W" x9.txt x9)"; go c-114 "$X9"
out="$(run c-114 LAND_TRAIN=1)"; has "9. setup: entry X queued" "queued as land queue entry 000008" "$out"
cp "$SR/c-114/lifetime/push-master/status" "$T/x9.status"
Y9="$(commit "$W" y9.txt y9)"; go c-114 "$Y9"
out="$(run c-114 LAND_TRAIN=1)"; has "9. setup: entry Y queued on top of X" "queued as land queue entry 000009" "$out"
out="$(train)"; has "9. setup: one train lands X and Y" "000008 000009" "$out"
out="$(run c-114 PUSH_CMD=status)"; tY="$(sed -n '1s/^PUSHED //p' <<<"$out")"
[[ "$(subj "$tY")" == *y9.txt && "$(rtop "$out")" == "$tY" ]] && pass "9. Y reads its own top" || { fail "9. Y top '$tY'"; printf '%s\n' "$out" | sed 's/^/    | /'; }
cp "$T/x9.status" "$SR/c-114/lifetime/push-master/status"
out="$(run c-114 PUSH_CMD=status)"; rc=$?; tX="$(sed -n '1s/^PUSHED //p' <<<"$out")"
[[ "$rc" == 0 && "$(subj "$tX")" == *x9.txt && "$(rtop "$out")" == "$tX" && "$tX" != "$tY" ]] &&
  pass "9. X (the same lane, the same train) reads its own top, not Y's" || { fail "9. X rc $rc top '$tX'"; printf '%s\n' "$out" | sed 's/^/    | /'; }

# 10. R7 r2 W2: a failed fetch never turns a landed entry into REFUSED
W="$(lanewt c-115)"; Z10="$(commit "$W" z10.txt z10)"; go c-115 "$Z10"
out="$(run c-115 LAND_TRAIN=1)"; has "10. setup: queued" "queued as land queue entry 000010" "$out"
M10="$(master)"
out="$(train)"; has "10. setup: the train lands it" "LANDED LAND-TRAIN: " "$out"
# the lane's origin/master as before the train (the lanes share the main
# clone's refs, which the train's fetch moved), and no fetch can move it
GD="$(git -C "$W" rev-parse --git-common-dir)"; case "$GD" in /*) ;; *) GD="$W/$GD" ;; esac
git -C "$W" update-ref refs/remotes/origin/master "$M10"
: >"$GD/refs/remotes/origin/master.lock"
out="$(run c-115 PUSH_CMD=status)"; rc=$?
rm -f "$GD/refs/remotes/origin/master.lock"
[[ "$rc" == 3 ]] && pass "10. no fetch of master: status exit 3" || { fail "10. status exit $rc"; printf '%s\n' "$out" | sed 's/^/    | /'; }
[[ "$(first c-115)" == "QUEUED $Z10" ]] && pass "10. the status file still says QUEUED" || fail "10. status first line: $(first c-115)"
grep -q '^REFUSED' <<<"$out" && fail "10. it read REFUSED" || pass "10. never REFUSED"
has "10. it says why" "still QUEUED, poll again" "$out"
out="$(run c-115 PUSH_CMD=status)"; rc=$?
[[ "$rc" == 0 && "$(subj "$(sed -n '1s/^PUSHED //p' <<<"$out")")" == *z10.txt ]] && pass "10. with the fetch back: PUSHED its own top" || { fail "10. rc $rc"; printf '%s\n' "$out" | sed 's/^/    | /'; }

# refused <case> <id> <head> <GO'd sha> <out> <rc> <master before> <entries before>
refused() {
  has "$1 REFUSED: it needs a delta GO" "REFUSED HEAD ${3:0:12} is not the GO'd ${4:0:12}" "$5"
  has "$1 the words" "it needs a delta GO; nothing pushed" "$5"
  [[ "$6" == 1 && "$(master)" == "$7" && "$(queued)" == "$8" ]] && ! on_master "$3" &&
    pass "$1 exit 1, master unchanged, nothing queued" || fail "$1 rc $6, entries $(queued) (was $8)"
  [[ "$(first "$2")" == REFUSED* ]] && pass "$1 the status file says REFUSED" || fail "$1 status first line: $(first "$2")"
  grep -q "try 1/" "$SR/$2/lifetime/push-master/log" 2>/dev/null && fail "$1 a push worker ran" || pass "$1 no push worker ran"
  local r; run "$2" PUSH_CMD=status >/dev/null; r=$?
  [[ "$r" == 1 ]] && pass "$1 status exit 1" || fail "$1 status exit $r"
}

# 11. R7 r2 N1 + N2: a dedent after the GO is another patch, and needs a delta GO
W="$(lanewt c-116)"; printf 'if x\n    y\n' >"$W/n11.txt"; git -C "$W" add n11.txt; git -C "$W" commit -qm "feat(x, SPL-1): n11"
N11="$(git -C "$W" rev-parse HEAD)"; go c-116 "$N11"
git -C "$W" reset -q --soft HEAD~1; printf 'if x\n  y\n' >"$W/n11.txt"; git -C "$W" add n11.txt; git -C "$W" commit -qm "feat(x, SPL-1): n11"
N11B="$(git -C "$W" rev-parse HEAD)"
[[ "$N11B" != "$N11" ]] && pass "11. setup: the dedent made a new head" || fail "11. setup: same head"
M11="$(master)"; Q11="$(queued)"
out="$(run c-116 LAND_TRAIN=1)"; rc=$?
grep -qF "the GO'd ${N11:0:12} is queued" <<<"$out" && fail "11. the GO'd sha rode on a whitespace-only change" || pass "11. no GO'd sha rides on a whitespace-only change"
refused "11." c-116 "$N11B" "$N11" "$out" "$rc" "$M11" "$Q11"

# 12. SPL-8354 (a): the GO'd head rebased next to a line master changed
git -C "$T/main" fetch -q origin && git -C "$T/main" checkout -q --detach origin/master
printf '%s\n' 1 2 3 4 5 6 7 8 9 >"$T/main/l12.txt"; git -C "$T/main" add l12.txt && git -C "$T/main" commit -qm "feat(x, SPL-1): l12.txt" && git -C "$T/main" push -q origin HEAD:master
W="$(lanewt c-117)"; sed -i 's/^6$/six/' "$W/l12.txt"; git -C "$W" commit -qam "feat(x, SPL-1): l12 six"
P12="$(git -C "$W" rev-parse HEAD)"; go c-117 "$P12"
git -C "$T/main" fetch -q origin && git -C "$T/main" checkout -q --detach origin/master
sed -i 's/^3$/three/' "$T/main/l12.txt"; git -C "$T/main" commit -qam "feat(x, SPL-1): l12 three" && git -C "$T/main" push -q origin HEAD:master
git -C "$W" fetch -q origin && git -C "$W" rebase -q origin/master
P12R="$(git -C "$W" rev-parse HEAD)"
[[ "$P12R" != "$P12" && "$(git -C "$W" show "$P12R" | git patch-id --verbatim | cut -d' ' -f1)" != "$(git -C "$W" show "$P12" | git patch-id --verbatim | cut -d' ' -f1)" ]] &&
  pass "12. setup: a clean rebase, but master's line is in the hunk: another patch" || fail "12. setup: the rebase kept the patch"
M12="$(master)"; Q12="$(queued)"
out="$(run c-117 LAND_TRAIN=1)"; rc=$?
refused "12." c-117 "$P12R" "$P12" "$out" "$rc" "$M12" "$Q12"

# 13. SPL-8354 (b): a new commit on a GO'd head
W="$(lanewt c-118)"; A13="$(commit "$W" a13.txt a13)"; go c-118 "$A13"
B13="$(commit "$W" b13.txt b13)"
M13="$(master)"; Q13="$(queued)"
out="$(run c-118 LAND_TRAIN=1)"; rc=$?
refused "13." c-118 "$B13" "$A13" "$out" "$rc" "$M13" "$Q13"

# 14. control: a GO'd sha the train landed as another sha blocks nothing
W="$T/wt/c-113"
git -C "$W" fetch -q origin
[[ "$(git -C "$W" log -1 --format='%ae %at %s' "$B9")" == "$(git --git-dir="$B" log --format='%ae %at %s' master | grep -F b9.txt)" ]] && ! on_master "$B9" &&
  pass "14. setup: the train landed B9 as another sha" || fail "14. setup: B9 landed as itself or not at all"
git -C "$W" -c advice.skippedCherryPicks=false rebase -q origin/master; C14="$(commit "$W" c14.txt c14)"
out="$(run c-113 LAND_TRAIN=1)"
has "14. a landed GO'd sha is not open: it pushes itself" "no GO ${C14:0:12} for c-113: it pushes itself" "$out"
out="$(verdict c-113)"
has "14. PUSHED by its own worker" "PUSHED $C14" "$out"

echo "spl-push-master-train: $fails failure(s)"
[[ "$fails" == 0 ]]
